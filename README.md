# Video Boss

Native Mac app (SwiftUI) mirroring the combined Android app
[Shosho-Video-Downloader-Android](https://github.com/shosho27/Shosho-Video-Downloader-Android):
download, transcript, trim, compress, Frames PDF, plus Whisper transcription (from Duly Noted).

**Version 0.2.0.** Download tab works (link, quality, custom name, folder, cancel, progress); Shane confirmed it 2026-12-12. Transcript and Trim & Prepare are placeholders. The repo will be made public when the app is ready, with an in-app updater (custom, via GitHub releases) as a feature.

Downloads use `yt-dlp` and `ffmpeg` found in the app's `Contents/Helpers` or Homebrew (`brew install yt-dlp ffmpeg`). Bundling them in the app is not done yet: Homebrew's yt-dlp is a Python script and can't be copied as is.


## Build
```
./build_app.sh   # -> dist/Video Boss.app
```

## Plan (checkpoints)
1. Download (bundled yt-dlp + ffmpeg, quality, custom name, cancel)
2. Transcript from captions
3. Trim & Prepare: trimmer, save clip, compress MP4, Frames PDF, batch queue
4. Whisper transcription for local files, no-caption videos and podcasts (RSS lookup)

Each checkpoint is shown to Shane running before it is called done.
