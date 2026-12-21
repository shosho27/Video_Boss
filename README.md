# Video Boss

A Mac app for downloading, trimming and transcribing videos and podcasts. Everything runs on your Mac: no account, no
cloud service, nothing to install besides the app.

**Version 0.16.0** · macOS 14.2 or later · Apple Silicon (M1 or newer)

## What it does

**Download**
- Paste a video link (YouTube and the 1,000+ sites [yt-dlp](https://github.com/yt-dlp/yt-dlp) supports) and save it
  as an MP4. Choose quality (best, up to 1080p, up to 720p), a file name and the folder. H.264 + AAC is preferred, so
  files play in QuickTime and edit anywhere.

**Transcript**
- **From a video link:** uses the video's own captions, so it's quick. A video with no captions has its audio downloaded
  and transcribed on your Mac.
- **From a podcast:** paste a Spotify or Apple Podcasts episode link, a podcast's own web page (Libsyn, Buzzsprout,
  Podbean, show websites…) or a direct MP3 link. Video Boss finds the episode's public audio file, saves it and
  transcribes it. A show's home page lists its episodes so you can pick one. (Spotify's own audio is copy-protected, so
  Spotify episodes are found in the show's public feed; Spotify-only shows can't be transcribed.)
- **From a file:** any audio or video file.
- Transcription uses [whisper.cpp](https://github.com/ggml-org/whisper.cpp) on your Mac (English). There are two
  accuracy levels; the speech model (57 MB or 181 MB) downloads once on first use, is checked by SHA-256, and is kept in
  `~/Library/Application Support/Video Boss/Models`.
- Show or hide timestamps, copy, export TXT or SRT subtitles, share.

**Trim & Prepare**
- Trim with a player and in/out points, then **Save clip**. Rotate videos in quarter turns.
- **Combine** several videos (each trimmed) into one, in the order you set.
- **Split at markers** into one file per section.
- **Compress** to a target size, with Small (480p) / Good (720p) / Sharp (1080p) suggestions sized for the trim.
- **Export frames** as PNG or JPEG images, or save the frame under the playhead at full quality.
- **Batch:** run Save clip, Compress or Export frames on every queued video, each with its own trim.

**Always**
- **Check for Updates** in the header updates the downloader engine (yt-dlp, checksum-verified) and installs new Video
  Boss versions from this repository's releases.
- The version number and a session log with **Copy log**, for sharing what happened.

## Control Video Boss with AI (MCP)

Open Video Boss and leave the **MCP** switch in the header enabled. Video Boss includes a standard local
Model Context Protocol (MCP) stdio server, usable by any client supporting MCP stdio servers. No network
server or separate runtime is required.

Add this server to your AI client's MCP configuration (adjust the app path to the installed location):

```json
{
  "mcpServers": {
    "video-boss": {
      "command": "/Applications/Video Boss.app/Contents/Helpers/VideoBossMCP",
      "args": []
    }
  }
}
```

In Codex CLI, for example:

```sh
codex mcp add video-boss -- "/Applications/Video Boss.app/Contents/Helpers/VideoBossMCP"
```

Restart the client after configuration. The AI can inspect the open queue, add local files, set an ordered timeline
of source ranges (including multiple cuts from one source and quarter-turn rotation), select and seek clips, preview the assembled edit,
export a new MP4, start local transcription, read SRT subtitles and cancel active work. It can poll status for
export/transcription progress and results. Source files remain intact. Disable the MCP switch to stop incoming
requests. Clients run under your macOS user account and can access the files you authorize them to use.

## Install

1. Download `VideoBoss-<version>.zip` from the [latest release](https://github.com/shosho27/Video_Boss/releases/latest)
   and unzip it.
2. Move **Video Boss** to your Applications folder.
3. The app isn't notarized by Apple, so macOS blocks the first launch. Try to open it once, then go to
   System Settings → Privacy & Security and click **Open Anyway**. After that it opens normally, and later versions
   install themselves through Check for Updates.

Everything Video Boss uses is inside the app: yt-dlp, ffmpeg, deno (which yt-dlp uses for YouTube) and whisper-cli.
Homebrew, Python and the like aren't needed.

Only download what you have the right to download.

## Build from source

Needs Xcode (or its command line tools) and [CMake](https://cmake.org/download/) to build whisper.cpp.

```
./build_app.sh   # -> dist/Video Boss.app
```

The build downloads its helpers once into `build/` (not in Git), each pinned by version and checked by SHA-256:
`Scripts/fetch_tools.sh` gets ffmpeg, deno and yt-dlp from their official releases, and `Scripts/build_whisper.sh`
builds whisper-cli from whisper.cpp's official source.

To publish a release (maintainers): bump the version in `Info.plist` and `VERSION`, add a `## <version>` section to
`CHANGELOG.md`, commit, then run `./release.sh`. It builds the app and publishes GitHub release `v<version>` with the zip
and a `version.json` that the in-app updater reads (it compares `versionCode`, the app's `CFBundleVersion`).

## License

Video Boss is free software under the [GNU General Public License v3](LICENSE).
It bundles ffmpeg (GPLv3), yt-dlp (Unlicense), deno (MIT) and whisper.cpp (MIT) as separate, unmodified programs;
see [Licenses/THIRD_PARTY_NOTICES.txt](Licenses/THIRD_PARTY_NOTICES.txt), also inside the app in
`Contents/Resources/Licenses`.

## Project notes

- **Status:** every feature above has been tried and confirmed by the maintainer, except: a video with no captions has
  only been tried with a clip that has no speech, and the app hasn't been tried on a Mac that never had Homebrew.
- [CHANGELOG.md](CHANGELOG.md): what changed in each version, what was tested and what was confirmed.
- [PARITY.md](PARITY.md): features kept in step with the companion Android app,
  [Shosho-Video-Downloader-Android](https://github.com/shosho27/Shosho-Video-Downloader-Android).
