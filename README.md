<img src="icon.png" width="128" alt="">

# Song Finder

A small Mac app that names the music in a video. Paste a link from YouTube, TikTok or another site, or drop in a video or audio file.

## Get it running

You need macOS 14 or later.

1. Download **SongFinder.dmg** from the [latest release](https://github.com/RO4449-cyber/song-finder/releases/latest), open it, and drag Song Finder into Applications.
2. Open Song Finder. macOS will block it the first time, because the app isn't signed with a paid Apple developer account. To allow it, go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
3. Click **Install** in the app. This happens once.

Install downloads Python, yt-dlp, ffmpeg and shazamio into `~/Library/Application Support/SongFinder` (about 460 MB). Nothing goes anywhere else. To remove them, delete that folder.

## Using it

- **Main song** stops at the first sure match. **Every song** checks the whole video and is slower.
- If links stop working, click the round arrow at the top right to update the tools.
- Shazam limits how often it can be asked. The app waits and tries again, then tells you if it is still refused.

## What leaves your Mac

The app downloads the sound from the link you paste, then sends short audio fingerprints to Shazam. The sound itself stays on your Mac and is deleted after each search.

## Build it yourself

Install Apple's command line tools (`xcode-select --install`), then run `./build.sh` in this folder. Add `--dmg` to make the DMG too.

## Files

- `SongFinder.swift`: the window and the installer
- `engine.py`: gets the sound, cuts it up and asks Shazam
- `icon.swift`: draws the app icon
- `build.sh`: builds the app

## Good to know

This project isn't connected to Shazam, Apple, YouTube, TikTok or Spotify. It reaches Shazam through [shazamio](https://github.com/shazamio/ShazamIO), which is unofficial and may stop working. Only use it with videos you're allowed to download.

## License

[MIT](LICENSE). The tools it installs have their own licenses.
