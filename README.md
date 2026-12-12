# Video Boss

Native Mac app (SwiftUI) mirroring the combined Android app
[Shosho-Video-Downloader-Android](https://github.com/shosho27/Shosho-Video-Downloader-Android):
download, transcript, trim, compress, Frames PDF, plus Whisper transcription (from Duly Noted).

**Version 0.14.0.** Download tab works (link, quality, custom name, folder, cancel, progress); Shane confirmed it 2026-12-12. Transcript tab (local Whisper, English) works; Shane confirmed it 2026-12-12. Transcript from a link (captions) works; Shane confirmed it 2026-12-12. Trim & Prepare: trimmer and Save clip work; Shane confirmed them 2026-12-12. Combine (join queued videos, each trimmed) and Split at markers work; Shane confirmed them 2026-12-12. Compress MP4 works; Shane confirmed it 2026-12-12. Small/Good/Sharp recommendations work; Shane confirmed them 2026-12-12. Export frames (PNG/JPEG, Full quality) and Save frame work; Shane confirmed them 2026-12-12; batch mode works; Shane confirmed it 2026-12-12. Podcast episode links (Spotify / Apple Podcasts) transcribe; Shane confirmed it 2026-12-12. Podcast web pages (episode audio, or an episode list for show pages) work; Shane confirmed them 2026-12-12. The repo will be made public when the app is ready, with an in-app updater (custom, via GitHub releases) as a feature.



## Build and release
Everything Video Boss runs is bundled inside the app (whisper-cli, ffmpeg, deno, yt-dlp); nothing is needed from Homebrew. `build_app.sh` runs `Scripts/fetch_tools.sh`, which downloads the pinned, checksum-verified helpers into `build/vendor` once. whisper-cli still comes from the sibling Duly-Noted build. Third-party licenses: `Licenses/`.

```
./build_app.sh   # -> dist/Video Boss.app
./release.sh     # bump Info.plist + VERSION first; publishes GitHub release v<version> with zip + version.json
```
The in-app updater reads `version.json` from the latest release and compares `versionCode` (CFBundleVersion). It only works once the repo is public.

## Plan (checkpoints)
1. Download (bundled yt-dlp + ffmpeg, quality, custom name, cancel)
2. Transcript from captions
3. Trim & Prepare: trimmer, save clip, compress MP4, Frames PDF, batch queue
4. Whisper transcription for local files, no-caption videos and podcasts (Spotify / Apple Podcasts episode links, via the public RSS feed) — podcasts confirmed by Shane 2026-12-12; podcast web pages confirmed by Shane 2026-12-12; no-caption videos fall back to audio + Whisper (tested here, not yet with a video that has speech)

Each checkpoint is shown to Shane running before it is called done.

## Speech engine
`build_app.sh` copies `whisper-cli` (whisper.cpp, static, Metal) from `../Duly-Noted/build/whisper-mac/bin/` (override with `WHISPER_CLI=`). Models (`base.en` 57 MB, `small.en` 181 MB) download on first use from huggingface.co, are SHA-256 verified, and live in `~/Library/Application Support/Video Boss/Models`. Audio is decoded by macOS, with an ffmpeg fallback for Opus/Vorbis.
