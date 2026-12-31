<img src="icon.png" width="128" alt="">

# Song Finder

A small Mac app that names the music in a video. Paste a link from YouTube, TikTok or another site, or drop in a video or audio file.

## Get it running

You need macOS 14 or later and Apple's command line tools (`xcode-select --install`).

1. Download this repository and open its folder in Terminal.
2. Run `./build.sh`.
3. Open **Song Finder** and click **Install**. This happens once.

Install downloads Python, yt-dlp, ffmpeg and shazamio into `~/Library/Application Support/SongFinder` (about 460 MB). Nothing goes anywhere else. To remove them, delete that folder.

## Using it

- **Main song** stops at the first sure match. **Every song** checks the whole video and is slower.
- If links stop working, click the round arrow at the top right to update the tools.
- Shazam limits how often it can be asked. The app waits and tries again, then tells you if it is still refused.

## What leaves your Mac

The app downloads the sound from the link you paste, then sends short audio fingerprints to Shazam. The sound itself stays on your Mac and is deleted after each search.

## Files

- `SongFinder.swift`: the window and the installer
- `engine.py`: gets the sound, cuts it up and asks Shazam
- `icon.swift`: draws the app icon
- `build.sh`: builds the app

## Good to know

This project isn't connected to Shazam, Apple, YouTube, TikTok or Spotify. It reaches Shazam through [shazamio](https://github.com/shazamio/ShazamIO), which is unofficial and may stop working. Only use it with videos you're allowed to download.

## License

[MIT](LICENSE). The tools it installs have their own licenses.
