# Video Boss

A Mac app for downloading, trimming and transcribing videos and podcasts. Everything runs on your Mac: no account, no
cloud service, nothing to install besides the app.

**Version 0.30.1** · macOS 14.2 or later · Apple Silicon (M1 or newer)

## What it does

**Download**
- Paste a video link (YouTube and the 1,000+ sites [yt-dlp](https://github.com/yt-dlp/yt-dlp) supports) and save it
  as an MP4. Choose quality (best, up to 1080p, up to 720p), a file name and the folder. H.264 + AAC is preferred, so
  files play in QuickTime and edit anywhere.
- **GameChanger (web.gc.com) game videos:** paste a game's Videos link. Video Boss opens the page in its own
  GameChanger window, where you sign in once (**GameChanger Sign-in…** reopens it; **Sign out** clears it). The
  game's videos are listed longest first with their length and date; tick the ones you want and **Download
  selected**. Progress shows in that window and they download one after another. Your account must be able to
  watch the video on web.gc.com. The sign-in stays in Video Boss's own web storage, and the temporary access cookies
  are blanked out of the session log.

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
- **Editing keys:** J plays backward, K pauses, L plays forward (press J or L again for 2×, 4×, 8×). I sets the start and
  O the end at the frame on screen. ← and → move one frame, or ten with Shift. Space plays the range and M adds a marker.
  ↑ and ↓ go to the previous and next marker.
- **Reveal in Finder:** click the folder on a loaded video, or right-click the video, to see its file.
- **Timeline:** arrows, circles, boxes, text and voiceovers each get their own colored row above the video. Drag a band to move it, or its
  right end to keep a drawing up longer. A freeze is a blue piece in the video row, as wide as it lasts: drag its right edge to change how
  long it holds, or its middle to move it. Zoomed out, a **Freeze** flag marks each one; click it to zoom in. ⌘Z undoes a whole drag.
- **Razor:** **⌘K** cuts the video at the frame on screen. Cut twice and the piece in between is selected, so **Delete** takes it out and
  closes the gap; **Option-Delete** takes it out and leaves a gap, which plays black and silent. Or pick **Razor** (**C**) and click the timeline
  where you want cuts, then **V** or Esc and click a piece to select it, such as the front or back. Delete on a gap closes it. ⌘Z undoes, and
  right-clicking a cut removes it or brings back what was taken out there. Your video file is never changed.
- **Keyboard shortcuts** are listed under **Help → Keyboard Shortcuts** (⌘/).
- **Zoom the timeline** with the **−** and **+** keys, **[** and **]**, or the buttons above it. It zooms in on the frame on screen, down to about two seconds, and
  follows along while playing. Drag the bar under the timeline, or scroll sideways, to look at another part.
- **Markers** can have a color and a note. **Find scenes** adds one at every cut; its arrow offers fewer or more.
- **Chapter list:** the left column shows your markers as chapters with their notes while you work, and highlights the one you're in.
  Click one to jump to it.
- **Panel:** press **H** to show or hide it. It has the settings of whatever is selected: color, thickness or text size, rotation, when it
  starts and how long it stays, each with a slider and a number box. Click a color to use it, or change it to any other; the palette is
  remembered. The lists of markers, drawings, freezes, voiceovers and captions are below. Drag its title to float it anywhere in the window,
  or to the right edge to dock it beside the video.
- **Draw** arrows, circles, boxes and text on the video. Each shows while its frame is frozen, then goes away, and is kept in every saved video and
  image. Drag a drawing to move it; ⌘Z undoes and Delete removes. **Double-click a text** to type on the video itself; Return starts a new
  line, and a click elsewhere or Esc finishes.
- **Animation:** drawings are drawn on stroke by stroke, like a coach on a whiteboard, and off again; text writes in from the left. In the panel,
  **Comes in** can also be Fade, Slide, Overshoot or Bounce, from any side, and **Goes away** Fade or Slide, each with its own time and easing. What you
  choose is used for the next drawing too. Select a drawing and drag the white dots on its band to change the times. **Animate drawings in
  this video** turns all of it off. Paused, and in saved images, drawings show complete.
- **Freeze** the frame on screen for 1 to 60 seconds, for example while a drawing explains it. Drawing something freezes its frame for 3 seconds
  by itself; drag its edge or set the length in the panel, or change or turn off the default in the **Freeze** menu under **When I draw**. The video is silent during a freeze.
- **Voiceover:** **Record voice** plays the video (muted, so it isn't picked up) while you talk, or **Audio file…** adds a
  recording you have. Under a voiceover the video's own sound is lowered, muted or kept. macOS asks for the microphone the first
  time. Recordings are kept in `~/Movies/Video Boss/Voiceovers`.
- **Captions:** make them from the speech in the trimmed range (on your Mac, English), load an SRT file, or type them. They become part of
  the picture, at the top or bottom; turn **Show captions** off to leave them out. They can be saved as SRT.
- **GIF, MP3 and contact sheet:** a looping GIF of up to 60 seconds, the clip's sound as MP3, or a printable PDF of pictures with
  their times, evenly spaced or one per marker with its note.
- **Chapters:** markers become chapters, titled with their notes, in videos made with Save clip, Export (as MP4) and Combine.
- **Projects:** save your videos, trims, markers, notes, cuts, drawings, freezes, voiceovers and captions to a `.videoboss` file from the **Project** menu (⌘S) and carry on
  later. **Save Project As…** (⇧⌘S) saves a copy under another name and carries on in it. Closing the window or quitting with unsaved edits asks first.
  **File → Open Recent** has your last ten.
  A project points to your videos and voiceovers, so keep those files. If a video was moved, Video Boss looks for it, also beside the
  project, and otherwise asks where it is; your edits go right back on it. Loading the missing video yourself does the same. Then save
  the project so it remembers the new place.
- **Resize the video** by dragging the handle under it. Double-click the handle to fit it to the window.
- **Combine** several videos (each trimmed) into one, in the order you set.
- **Split at markers** into one file per section.
- **Export** with a preset; the line under the menu shows the resolution, format and about how big the file gets:
  - **Everyday:** Small 480p, Good 720p, Sharp 1080p. **High quality:** HQ 720p, HQ 1080p, 4K HEVC.
  - **YouTube and Vimeo:** Upload 720p, 1080p and 4K, up to 60 fps.
  - **Size limit:** Under 10 MB, Under 25 MB or your own size. The resolution and frame rate follow from the length. Two passes give the best picture for
    the size; one pass is quicker.
  - **Editing in Premiere:** ProRes 422, LT and Proxy, as .mov with uncompressed sound. These files are big and have no chapters.

  **Customize** changes the longest side, frame rate, quality, passes or sound. Nothing is ever made larger than the video itself, and every edit goes along.
- Every MP4 is **web optimized**: it starts playing online before it has fully loaded.
- **Export frames** as PNG or JPEG images, or save the frame under the playhead at full quality.
- **Batch:** run Save clip, Export or Export frames on every queued video, each with its own trim.

**Between tabs**
- A video you downloaded or have open can go straight to another tab: **Trim / Export** and **Transcribe** send it
  across, and **From another tab** in Transcript and Trim & Prepare lists this session's downloads, open videos and saved
  clips. Transcribe in Trim & Prepare sends the whole video; for just a part, save the clip and pick that.

**Always**
- **Check for Updates** in the header updates the downloader engine (yt-dlp, checksum-verified) and installs new Video
  Boss versions from this repository's releases.
- The version number and a session log with **Copy log**, for sharing what happened.

## Control Video Boss with AI (MCP)

Video Boss includes a local Model Context Protocol (MCP) server for AI apps that run on your Mac. Open Video Boss and
click **AI assistant…** at the top of the window. The Claude app, Claude Code (Terminal), ChatGPT (Codex), Gemini CLI, Antigravity, Grok, OpenCode and
"Other apps" each have:

- **a switch.** Every app starts **off** and no MCP tool can turn one on. Switching one off takes effect at its next
  request and stops its jobs; the others carry on. The **MCP** switch in the main window stops every app at once.
- **an Add button** that starts the setup. **Add to Claude** opens the Claude app with Video Boss filled in, and you
  click Install there. The other buttons add Video Boss with that app's own `mcp add`
  command; then reopen the app. "Other apps" has settings to copy instead. **Steps** shows what to do and the command.
- **a status line:** switched off, not added yet, added, connected, and when it last used Video Boss.

The switches keep apps apart for you; they aren't passwords. Apps are told apart by the `app=` part of the command, or by
name if you connected one before 0.19.0. Phones and websites can't connect, because the server runs only on your Mac.

Agents can export, save with any Export preset, split, find scenes, save frames, make GIFs, MP3s and contact sheets, download and transcribe. They can set markers, drawings, freezes, voiceovers and captions, and save or open projects. Only you can record with the microphone. Each request is a **job** with its own ID:
it runs apart from the window, saves into its own new folder (default `~/Movies/Video Boss`) and never overwrites a
file, so several agents can work at once. Agents can also show you an edit in the window, but can't replace a queue
that changed since they read it. Turning MCP off, or closing Video Boss, stops their jobs.

Transcript and caption wording is returned only when an agent calls `read_transcript` or `read_captions`; it then goes to that AI service.

To add it to Claude Code yourself:

```sh
claude mcp add --scope user videoboss -- '/Applications/Video Boss.app/Contents/Helpers/VideoBossMCP' app=claude-code
```

If you move Video Boss, set up each AI app again. Checks (made-up media, temporary folders; the three suites can run at the same time):

```sh
python3 Scripts/mcp_checks.py "dist/Video Boss.app" jobs     # or: guards, apps
```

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

- **Status:** every feature above has been tried and confirmed by the maintainer, except: AI apps other than Claude haven't been tried through
  the AI assistant panel, exporting a clip of two hours or more, opening the ProRes files in Premiere and uploading to YouTube or Vimeo haven't been checked, a video with no captions has only been tried with a clip that has no speech, and the app hasn't been tried on a Mac that never had Homebrew.
- [CHANGELOG.md](CHANGELOG.md): what changed in each version, what was tested and what was confirmed.
- [PARITY.md](PARITY.md): features kept in step with the companion Android app,
  [Shosho-Video-Downloader-Android](https://github.com/shosho27/Shosho-Video-Downloader-Android).
