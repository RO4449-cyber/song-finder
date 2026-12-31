"""Finds the song in a link or a media file. Prints one JSON object per line."""
import asyncio, json, os, re, signal, subprocess, sys, tempfile

import aiohttp
import imageio_ffmpeg
from shazamio import Shazam

CLIP = 12             # seconds sent per check
QUICK_PARTS = 10      # parts checked in quick mode
FULL_STEP = 20        # seconds between parts in full mode
FULL_PARTS = 120
AGREE = 2             # quick mode stops once this many parts agree
TIMEOUT = 15          # seconds to wait for one answer
GAP = 1.5             # pause between checks, so Shazam doesn't start refusing
WAITS = (10, 20, 30, 45)  # pauses when Shazam says "too many requests"
FFMPEG = imageio_ffmpeg.get_ffmpeg_exe()


def emit(kind, **data):
    print(json.dumps({"type": kind, **data}), flush=True)


def tidy_link(link):
    """YouTube 'sound' pages (/source/ID/shorts) aren't videos; use the video they came from."""
    m = re.match(r"https?://(?:www\.|m\.)?youtube\.com/source/([\w-]{11})(?:[/?]|$)", link)
    return f"https://www.youtube.com/watch?v={m[1]}" if m else link


def download(link, folder):
    from yt_dlp import YoutubeDL

    class Quiet:
        def debug(self, _): pass
        def info(self, _): pass
        def warning(self, _): pass
        def error(self, _): pass

    options = {
        "format": "bestaudio/best", "noplaylist": True, "playlist_items": "1",
        "outtmpl": os.path.join(folder, "media.%(ext)s"),
        "logger": Quiet(), "noprogress": True, "socket_timeout": 20,
        "ffmpeg_location": FFMPEG,
    }
    with YoutubeDL(options) as ydl:
        info = ydl.extract_info(tidy_link(link), download=True)
    if info.get("entries"):
        info = next(iter(info["entries"]))
    files = [f for f in os.listdir(folder) if f.startswith("media.") and not f.endswith(".part")]
    if not files:
        raise RuntimeError("Nothing was downloaded from that link.")
    if info.get("title"):
        emit("source", title=info["title"])
    if info.get("track"):
        emit("credit", title=info["track"], artist=info.get("artist") or "")
    return os.path.join(folder, files[0])


def to_wav(source, folder):
    wav = os.path.join(folder, "audio.wav")
    run = subprocess.run(
        [FFMPEG, "-v", "error", "-nostdin", "-y", "-i", source, "-vn", "-ac", "1", "-ar", "16000", wav],
        capture_output=True, text=True)
    if run.returncode or not os.path.exists(wav) or os.path.getsize(wav) < 16000:
        raise RuntimeError("I couldn't find any sound in that file.")
    return wav, (os.path.getsize(wav) - 44) / 32000


def pick_starts(length, full):
    last = max(0, length - CLIP)
    if full:
        count = min(FULL_PARTS, int(last // FULL_STEP) + 2)
    else:
        count = min(QUICK_PARTS, int(last // 5) + 1)
    if last < 1 or count < 2:
        return [0]
    starts = [last * i / (count - 1) for i in range(count)]
    if full:
        return starts
    # Quick mode: spread out the first checks so it can stop early.
    return starts[::3] + starts[1::3] + starts[2::3]


class Busy(Exception):
    """Shazam answered "too many requests"."""


class Client:
    """Replaces shazamio's own client, which retries refusals rapidly and silently."""

    def __init__(self, session):
        self.session = session

    async def request(self, method, url, **options):
        async with self.session.request(method, url, **options) as reply:
            if reply.status == 429:
                raise Busy
            reply.raise_for_status()
            return await reply.json(content_type=None)


async def check(shazam, wav, start, folder):
    clip = os.path.join(folder, "clip.wav")
    cut = await asyncio.create_subprocess_exec(
        FFMPEG, "-v", "error", "-nostdin", "-y", "-ss", str(start), "-t", str(CLIP), "-i", wav, clip)
    await cut.wait()
    return (await asyncio.wait_for(shazam.recognize(clip), TIMEOUT)).get("track")


async def identify(wav, length, folder, full):
    starts = pick_starts(length, full)
    waits, hits, silent, done, busy = list(WAITS), {}, 0, 0, False
    emit("progress", done=0, total=len(starts))
    async with aiohttp.ClientSession() as session:
        shazam = Shazam(http_client=Client(session))
        for start in starts:
            track, failures = None, 0
            while True:
                try:
                    track = await check(shazam, wav, start, folder)
                    break
                except Busy:
                    if not waits:
                        busy = True
                        break
                    pause = waits.pop(0)
                    emit("status", text=f"Shazam is busy. Trying again in {pause} seconds…")
                    await asyncio.sleep(pause)
                    emit("status", text="Listening for songs…")
                except Exception:
                    failures += 1
                    if failures == 2:
                        silent += 1
                        break
                    await asyncio.sleep(2)
            if busy:
                break
            done += 1
            if track:
                key = str(track.get("key") or track["title"])
                hits[key] = hits.get(key, 0) + 1
                emit("match", key=key, title=track["title"], artist=track.get("subtitle", ""),
                     url=track.get("url") or "", cover=(track.get("images") or {}).get("coverart") or "",
                     at=int(start), parts=hits[key])
                if not full and hits[key] >= AGREE:
                    break
            emit("progress", done=done, total=len(starts))
            await asyncio.sleep(GAP)
    emit("done", found=len(hits), checked=done, total=len(starts), unanswered=silent, busy=busy)


def main():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))  # Stop button: still clean up temp files
    source, full = sys.argv[1], "--all" in sys.argv[2:]
    with tempfile.TemporaryDirectory(prefix="songfinder-") as folder:
        try:
            if re.match(r"https?://", source, re.I):
                emit("status", text="Getting the sound from the link…")
                source = download(source, folder)
            elif not os.path.isfile(source):
                raise RuntimeError("That isn't a link or a file I can open.")
            emit("status", text="Preparing the sound…")
            wav, length = to_wav(source, folder)
            emit("status", text="Listening for songs…")
            asyncio.run(identify(wav, length, folder, full))
        except Exception as error:
            text = re.sub(r"\x1b\[[0-9;]*m", "", str(error)).removeprefix("ERROR: ")
            text = re.sub(r"^\[[^\]]+\] (\S+: )?", "", text)  # drop yt-dlp's "[site] id: " prefix
            emit("error", text=text[:400] or "Something went wrong.")
            sys.stdout.flush()


if __name__ == "__main__":
    main()
