# Mac ↔ Android parity

Rule (Shane, 2026-12-12): everything added to Video Boss (Mac) must also go into the Android app,
[Shosho-Video-Downloader-Android](https://github.com/shosho27/Shosho-Video-Downloader-Android), and Video Boss mirrors the
whole Android app. Update this file whenever a feature is confirmed on either side.

## Android still needs (built and confirmed on Mac)
- [x] Local Whisper transcription of downloaded or local audio/video — confirmed on Android 0.5.0 2026-12-12 (Transcribe a file… / Transcribe download)
- [x] Combine: join queued videos in order, each trimmed, scaled to fit the first video's frame, silent where there is no audio. Queue reordering. — confirmed on Android 0.7.0 2026-12-12 (◀ Earlier / Later ▶ buttons)
- [x] Split at markers: add markers at the playhead, export one MP4 per section inside the trim range. — confirmed on Android 0.6.4 2026-12-12 (markers listed, not drawn on the timeline)
- [x] Download → Transcribe hand-off button — confirmed on Android 0.5.0 2026-12-12
- [x] Save frame: save the frame under the playhead as a full-resolution PNG/JPEG. — confirmed on Android 0.6.1 2026-12-12 (PNG)
- [x] Frames as PNG images with Full quality instead of PDF (Shane decided 2026-12-12: no PDF, PNG) — confirmed on Android 0.7.1 2026-12-12
- [x] Compress recommendations: Small (480p24) / Good (720p30) / Sharp (1080p30) buttons with the MB each needs for the trim. — confirmed on Android 0.6.2 2026-12-12 (Mac 0.19.1 also keeps each size below the source's own bitrate; Android does not)
- [x] Prefer H.264 + AAC when downloading — confirmed on Android 0.6.3 2026-12-12
- [x] Display name "Video Boss" and the new icon (Shane chose this 2026-12-12) — confirmed on Android 0.8.0 2026-12-12

- [x] Podcast episode links (Spotify / Apple Podcasts → public RSS audio → Whisper) — confirmed on Mac 2026-12-12; confirmed on Android 0.6.0 2026-12-12
- [x] No-caption video links fall back to downloading the audio and running Whisper — on Mac since 0.14.0; confirmed on Android 0.5.1 2026-12-12
- [x] Podcast web pages: episode page → its audio; show page → episode list from the RSS feed — confirmed on Mac 2026-12-12; confirmed on Android 0.6.0 2026-12-12

## Mac still needs (exists on Android)
- [x] Transcript from a link's captions — confirmed on Mac 2026-12-12
- [x] Compress MP4 to a size target — confirmed on Mac 2026-12-12 (Mac 0.19.0 allows up to 50,000 MB; Android still stops at 500 MB)
- [x] Frames: Mac exports PNG/JPEG images (with Full quality) instead of PDF — Shane's choice, confirmed 2026-12-12. Decide whether Android switches too.
- [x] Batch: Save clip / Compress / Export frames on every queued video — confirmed on Mac 2026-12-12
- [x] In-app yt-dlp update, one-click Check for Updates, app self-update via GitHub releases — confirmed on Mac 2026-12-12 (self-update install tested 2026-12-12 after the repo went public)
- [x] All helpers bundled in the app (ffmpeg, deno, yt-dlp, whisper-cli), checksum-pinned, no Homebrew — confirmed on Mac 2026-12-12
- [x] Share — confirmed on Mac 2026-12-12
- [ ] Mac 0.20.0, not on Android: find scenes, marker colors and notes, markers as chapters, projects, resizable video.
- [ ] Mac 0.21.0, not on Android: arrows, circles, boxes and text drawn on the video.
- [ ] Mac 0.22.0, not on Android: freeze frames, voiceovers, captions in the picture, GIF, MP3 and contact sheets.
- [ ] Mac 0.23.0, not on Android: chapter list with notes, recent projects. (The ↑ ↓ marker keys need a keyboard.)
- [ ] Mac 0.24.0, not on Android: timeline zoom.
- [ ] Mac 0.26.0, not on Android: timeline rows for drawings and voiceovers, freezes as draggable pieces, freeze flags.
- [ ] Mac 0.27.0, not on Android: panel with any color, exact sizes and rotation for drawings.
- [ ] Mac 0.28.0, not on Android: drawings animate in and out; typing text right on the video.
- [ ] Mac 0.29.0, not on Android: razor, taking pieces out with or without a gap.
- [ ] Mac 0.30.0, not on Android: projects ask where a missing video is.
- [ ] Mac 0.31.0, not on Android: Export presets instead of Compress (HQ, 4K HEVC, uploads, 10 and 25 MB, ProRes), one or two passes, web optimized files with chapters. Android keeps Compress. — Export box confirmed on Mac 2027-01-02
