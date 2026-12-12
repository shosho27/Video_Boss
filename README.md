# Video Boss

Native Mac app (SwiftUI) mirroring the combined Android app
[Shosho-Video-Downloader-Android](https://github.com/shosho27/Shosho-Video-Downloader-Android):
download, transcript, trim, compress, Frames PDF, plus Whisper transcription (from Duly Noted).

**Version 0.1.0 — skeleton only.** Window, version header and session log run; every tab is a placeholder.
No logo or app icon yet (waiting on Shane's assets).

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
