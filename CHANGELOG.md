# Changelog

## 0.4.0 - 2026-12-12
- Trim & Prepare: open several videos (or drop them, or send from Download), queue list, player, thumbnail strip with start/end handles and scrubbing, play strictly within the range, typed Start/End times with ±0.1s/±1s nudges, Save clip as a separate high-quality MP4 next to the source (never modifies the original), progress and cancel.
- Tested here: the export settings cut a 2.3–8.7 s range to exactly 6.4 s, kept 320×240 and H.264/AAC. Confirmed by Shane: the trimmer works.

## 0.3.0 - 2026-12-12
- Transcript tab: choose or send a downloaded file, local Whisper transcription, model download with checksum, timestamps toggle, copy, export TXT/SRT. Confirmed by Shane: Transcribe works (model download and transcription run). Also tested here: audio decode incl. Opus via ffmpeg, SRT timestamps. Not specifically confirmed by Shane: the H.264/AAC download change, Export TXT/SRT, the accuracy (small.en) model.
- Downloads now prefer H.264 + AAC so MP4s play in QuickTime (previously Best could pick AV1 + Opus). Side effect: Best is capped at what YouTube offers as H.264, usually 1080p.

## 0.2.0 - 2026-12-12
- Download tab: link, quality (best / 1080p / 720p), optional custom file name, save folder, cancel, progress, show in Finder. Uses yt-dlp and ffmpeg from Helpers or Homebrew.
- Supplied artwork used as the app icon.
- Confirmed by Shane: download works. Not yet done: bundled yt-dlp/ffmpeg, in-app yt-dlp update, numbering for duplicate default titles.

## 0.1.0 - 2026-12-12
- Project skeleton: SwiftUI window, version header, session log with Copy log, placeholder tabs.
