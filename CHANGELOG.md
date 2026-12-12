# Changelog

## 0.3.0 - 2026-12-12
- Transcript tab: choose or send a downloaded file, local Whisper transcription, model download with checksum, timestamps toggle, copy, export TXT/SRT. Confirmed by Shane: Transcribe works (model download and transcription run). Also tested here: audio decode incl. Opus via ffmpeg, SRT timestamps. Not specifically confirmed by Shane: the H.264/AAC download change, Export TXT/SRT, the accuracy (small.en) model.
- Downloads now prefer H.264 + AAC so MP4s play in QuickTime (previously Best could pick AV1 + Opus). Side effect: Best is capped at what YouTube offers as H.264, usually 1080p.

## 0.2.0 - 2026-12-12
- Download tab: link, quality (best / 1080p / 720p), optional custom file name, save folder, cancel, progress, show in Finder. Uses yt-dlp and ffmpeg from Helpers or Homebrew.
- Supplied artwork used as the app icon.
- Confirmed by Shane: download works. Not yet done: bundled yt-dlp/ffmpeg, in-app yt-dlp update, numbering for duplicate default titles.

## 0.1.0 - 2026-12-12
- Project skeleton: SwiftUI window, version header, session log with Copy log, placeholder tabs.
