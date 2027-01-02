# Changelog

## 0.31.0 - 2027-01-02
One Export box with presets instead of Compress MP4, asked for by Shane.
- Presets: Small 480p, Good 720p, Sharp 1080p; HQ 720p, HQ 1080p, 4K HEVC; Upload 720p, 1080p and 4K for YouTube and Vimeo; Under 10 MB, Under 25 MB or your own size; ProRes 422, LT and Proxy for Premiere. The last one used is remembered.
- The line under the menu shows the resolution, frame rate, format and about how big the file gets. Customize has the longest side, frame rate, quality, passes and sound.
- Quality presets keep the quality the same and let the size follow, where Compress aimed for a size. They also use a slower, better encoder setting, so exports take longer. On four pieces of a real game, 720p at this setting scored 95 of 100 for likeness to the source, against 91.5 before, in files about a fifth bigger.
- A video that is already heavily compressed isn't made bigger by the everyday presets: Export first tries a few moments of it and adjusts.
- Size limits use two passes, or one if you want it quicker. A file that comes out over the limit is made again. MB now means 1,000,000 bytes, as in Finder.
- Sound is stereo, up to 320 kbps for uploads. Compress made it mono at 64.
- Fixed: a video with chapters wasn't web optimized, because adding chapters moved its index to the end. Every MP4 now starts playing online before it has loaded, chapters or not.
- MCP: `compress` takes `preset` and `passes`; `target_mb` and `quality` work as before.
- HandBrake's presets were the example; the settings and code are our own.
- New `Scripts/ui_checks.sh export` saves with every preset and reads the files back. All 22 check suites pass; two that time playback missed once while the Mac was busy encoding 4K, and passed every time without it. Not tested: a whole two-hour game, importing the ProRes files in Premiere, and real uploads. Shane confirmed the Export box on 2027-01-02 ("Looks good").

## 0.30.1 - 2027-01-02 (released with 0.31.0)
Two things Shane ran into on the timeline.
- Playing with J and L stops on freezes at every speed, forward and backward. Before, only normal speed did. The freeze goes by as fast as the rest: 3 seconds take 1.5 at 2×.
- During a freeze, L goes faster, J turns around and K stops. Jumping to a place before a freeze while playing now stops on it too.
- A freeze's blue label above the video is exactly as wide as the freeze, like its arrow or text. It used to be as wide as its words. All of them get narrower together when zooming out, and stay easy to click.
- Tested with all 21 check suites, `Scripts/ui_checks.sh shuttle` being new. Not yet seen by Shane.

## 0.30.0 - 2027-01-02 (released with 0.31.0)
Projects whose video has moved, reported by Shane.
- Opening a project whose video can't be found asks where it is and says which edits are waiting. Show it the video, whatever its name is now, and every edit goes back on it. Others missing from the same folder are found along with it.
- Not now keeps the project open with its edits. The video's place then has a **Find Video…** button, which is also in the video's right-click menu.
- Loading the missing video yourself puts it under its edits. Before, it was added as a second video without any.
- A video or voiceover of another length is never put in by itself, not even with the same name in the expected place. An older project, which doesn't know the length, asks you to check.
- Finding one video only brings along files from the same old folder. Loading a video whose name fits two missing ones asks which it is.
- The project keeps pointing to its own video until the new one has fully loaded.
- Asks before using a video of another length, because markers and drawings could land in the wrong places. Projects now remember the length; older ones go by where the clip ended.
- Fixed: after a folder was copied to another drive, the project could follow its video into the Trash instead of finding the copy right beside it.
- Closing the window with unsaved edits asks whether to save them, as quitting and opening another project already did. Not saving keeps them until Video Boss quits.
- MCP: find_video does the same for a clip whose error in status says the video is missing.
- Tested with all 20 check suites; the new `Scripts/ui_checks.sh close` runs the real app window. Shane confirmed on 2027-01-02 that his real project, moved to another drive, came back with all its edits. Not yet tried by hand: the dialogs that ask where a video is, and the save question when closing the window.

## 0.29.0 - 2027-01-02 (released with 0.31.0)
Step 4 of `TIMELINE_PLAN.md`: the razor.
- ⌘K cuts at the frame on screen, and the Razor tool (C) cuts where you click the timeline. After a second cut, the piece between the two is selected. Click any other piece to select it. V or Esc puts the Razor away, as in Premiere.
- Delete takes the selected piece out and closes the gap. Option-Delete leaves a gap, which plays black and silent; Delete on a gap closes it. The panel has the same as buttons. The last piece can't be removed.
- ⌘Z undoes each step. Right-click a cut to remove it, or to bring back what was taken out there. The video file itself is never changed.
- Playing, J and L, stepping and the white line go over what was taken out. Playing may hitch for a moment at a cut; saved files don't.
- Save clip, Compress MP4, Split, Combine, GIF, MP3, exported frames, contact sheets and chapters all leave it out, to the frame.
- When a cut leaves less than 0.1 seconds between two markers, Split adds it to the part next to it, so no footage is lost.
- Drawings, freezes, markers and captions on a removed piece go with it, and come back with it.
- Projects keep cuts. Older versions open such a project but show the whole video.
- MCP: `removed` and `cuts` on every job that makes a file, a set_cuts tool, and both in status.
- Tested with all 19 check suites. The new `Scripts/ui_checks.sh razor` reads saved files frame by frame. Not tested: real game footage. Not yet seen by Shane.

## 0.28.0 - 2027-01-02 (released with 0.31.0)
Step 3 of `TIMELINE_PLAN.md`, and typing on the video.
- Drawings animate in and out. Draw on and Draw off are the default, half a second each: arrows, circles and boxes stroke by stroke, text from the left. Also Fade, Slide (four sides), and Overshoot and Bounce for coming in. Draw, Fade and Slide ease in and out, in or out.
- Set in the panel, separately for in and out, for one drawing, every drawing or new ones. The last choice is remembered. One switch turns animation off for a whole video.
- Slopes on a band show the in and out times. On the selected band, drag the white dots to change them; one ⌘Z undoes the drag. When a drawing isn't up long enough for both, they share the time.
- The same in the playing preview and in saved clips, compressed files, splits, GIFs and combined videos. Saved images and contact sheets show drawings complete.
- Double-click a text to type right on the video. A newly placed text opens the same way. Return makes a new line; Esc or a click elsewhere finishes. One ⌘Z takes back everything typed, and a text left empty goes away.
- Compress MP4 renders animated drawings first, so it takes longer with them than without.
- MCP: `animate_in` and `animate_out` on drawings, and `animate` for a whole clip. Drawings sent without them are drawn on and off.
- Drawings in projects from before this version don't animate until you choose to. Projects from this version open in older ones, which ignore it.
- Going to another video while typing keeps the words and their undo step in the video they belong to.
- With two freezes less than 0.04 seconds apart, a drawing always belongs to the nearest one: when it is added, moved, removed, or opened from a project.
- Tested with all 18 check suites, `Scripts/ui_checks.sh animation` among them. Not tested: real game footage. Not yet seen by Shane.

## 0.27.0 - 2027-01-02 (released with 0.31.0)
Step 2 of `TIMELINE_PLAN.md`.
- New panel for settings and lists. H shows and hides it. It starts docked at the right edge; drag its title to float it inside the window, and it remembers its place. A window under 940 points wide has no room to dock it, so there it floats.
- Drawings: any color, exact thickness or text size, and rotation, with a slider and a number box for each. Kept in saved videos, images and projects. One ⌘Z undoes a whole slide.
- A palette of colors that can be changed, added to and removed from. It belongs to the app, not to a project. Changing a color changes the selected drawing, not others already drawn with it.
- Times in the panel: when a drawing starts, how long its frame freezes, and how long it stays after that.
- The lists of markers, drawings, freezes, voiceovers and captions moved from under the timeline into the panel, which leaves the video more room. Color and size moved there from the toolbar.
- Clicking a freeze selects it: its length shows in the panel, and Delete removes it.
- Reveal in Finder for each loaded video: the folder button on its row, or right-click it.
- MCP: drawings take any color as #RRGGBB, `size_pixels` and `rotation`.
- Fixed, found in review: typing words didn't get its own undo step, for drawings and captions, so ⌘Z could take back an earlier edit with it. Undo no longer runs two rotations together with a drag between them.
- Fixed, found in review: a drawing that starts within 0.02 seconds of a freeze now starts on its frame. Before, one that stays longer than the freeze showed on the timeline during it but not in the video. Also fixed in saved projects and through the MCP.
- Projects with the new settings open in older versions, which ignore them.
- Tested with the new `Scripts/ui_checks.sh panel` and every other suite. Not tested: dragging a slider with a real mouse, the Mac's color window by hand, real game footage. Not yet seen by Shane.

## 0.26.0 - 2027-01-02 (released with 0.31.0)
Step 1 of `TIMELINE_PLAN.md`, agreed with Shane.
- New timeline: a colored row with an icon for each kind of drawing and for voiceovers. Drawings that show together get a line each. Bands can be dragged, and a drawing's right end stretched past its freeze. Dropped near a freeze, a drawing snaps onto it.
- A freeze takes up its real length in the video row, and what follows moves over, as in the saved video. Drag its right edge to change its length, or its middle to move it with its drawings. One ⌘Z undoes a whole drag.
- Zoomed out, flags show freezes too narrow to grab. Close ones share a flag, such as "3 freezes". Clicking one zooms in.
- The white line moves through a freeze while the picture stands still.
- The drawing tools and Freeze moved next to the zoom buttons, right above the timeline. The key help moved to Help → Keyboard Shortcuts (⌘/).
- The window does less work while a video plays. The video keeps at least 40% of the space however many rows there are, unless its size was set by hand.
- Fixed: a freeze made by a new drawing didn't hold drawings already on that frame, so they stayed up after it.
- Fixed, found in review: a drawing added up to 0.02 seconds off a frozen frame never showed during the freeze, also in saved projects; a voiceover could be moved to the very end, where nothing of it played.
- Tested with `Scripts/ui_checks.sh timeline` (real drags and clicks on made-up videos, compared with the saved file) and every other suite. Not tested: real game footage. Not yet seen by Shane.

## 0.25.0 - 2027-01-01 (released with 0.31.0)
- A drawing goes away when its freeze ends, whatever the freeze's length. Moving the freeze moves its drawings. To leave one up after the freeze, choose **while frozen → Keep it 3 seconds longer** in the Draw list. Drawings without a freeze still show for three seconds.
- Projects saved by 0.23.0 or 0.24.0 get this too, for drawings whose times weren't changed.
- Fixed: jumping to a drawing could land a thousandth of a second before it, so it didn't show.
- Fixed: drawing while the video played could put the drawing on a slightly earlier frame than the one on screen.
- Asked for by Shane. Tested in saved and compressed videos and in the window, with made-up videos. Not yet seen by Shane.

## 0.24.0 - 2027-01-01 (released with 0.31.0)
- Timeline zoom: the − and + keys, [ and ], or the buttons under the timeline, each step half or twice as close, from the whole video down to about two seconds. It zooms around the frame on screen, loads new small pictures for the part in view, follows along while playing and goes along when you jump to a marker. A bar beside the buttons shows where you are and can be dragged. No pinch zoom, as Shane asked.
- Trim handles, markers, drawings, freezes and voiceovers stay at the right time at every zoom. Zooming changes no edits and isn't saved in projects.
- Tested with `Scripts/ui_checks.sh zoom` (real clicks, drags and key presses on a made-up 40-minute video) and every other suite. Not tested: scrolling sideways on a real trackpad, and real game footage. Not yet seen by Shane.

## 0.23.0 - 2027-01-01 (released with 0.31.0)
- Chapter list in the left column, under the videos: every marker with its color, time and full note, filling in as markers are dropped and notes typed. The chapter on screen is highlighted; click one to jump to it. Markers outside the trim are dimmed, because saved videos won't have them.
- ↑ and ↓ go to the previous and next marker, and the video keeps playing if it was. With no markers, they move through the video list as before.
- Drawing an arrow, circle, box or text freezes that frame for 3 seconds. Change each freeze's length in the list; **Freeze → When I draw** changes the default or turns it off. Several drawings on one frame share a freeze. It moves and goes with its drawing, and one ⌘Z takes both away. Drawings an AI app adds don't freeze unless it asks for it.
- Open Recent in the File menu and the Project menu: the last ten projects you opened or saved. Projects opened by an AI app aren't added.
- Asked for by Shane. Tested with real key presses and made-up videos in every suite. Not tested: clicking Open Recent in the real menu bar. Not yet seen by Shane.

## 0.22.0 - 2027-01-01 (released with 0.31.0)
Last planned step of bringing Shosho Video Frame Capture's features into Video Boss.
- Freeze: holds the frame on screen for 1 to 60 seconds. Drawings on that frame stay up during the freeze, and later drawings, captions and chapters move with it.
- Voiceover: record with the microphone while the video plays, or add an audio file. The video's own sound is lowered to 20%, muted or kept. A voiceover carries on through a freeze.
- Captions: made from speech on the Mac, loaded from SRT or typed; top or bottom, three sizes, and can be switched off or saved as SRT.
- All of these are in Save clip, Split, Combine, Compress MP4, GIF and projects, play in the window, and undo with ⌘Z. MP3 has the freezes and voiceovers; saved images and contact sheets have the captions.
- New: Save GIF (12 frames a second, up to 60 seconds), Save MP3 (128, 192 or 320 kbps) and Save contact sheet (a Letter-size PDF, evenly spaced or one picture per marker).
- MCP: new gif, mp3, contact_sheet, set_freezes, set_voiceovers, set_captions and read_captions tools, and the other jobs accept freezes, voiceovers and captions. captions_job captions a video from a finished transcribe job without sending the wording to the AI service.
- Drawings and captions are now painted frame by frame. 1,500 captions on a 4K clip peaked at about 500 MB of memory; macOS's own method needed about 10 GB. The combined-queue preview now shows drawings and captions.
- Tested with `Scripts/ui_checks.sh extras` and every other suite, measuring frames, sound levels and times in the saved files. Not tested: recording with a real microphone, hearing a voiceover in the window, real game footage, and a full-length game. Not yet seen by Shane.

## 0.21.0 - 2027-01-01 (released with 0.31.0)
Second step of bringing Shosho Video Frame Capture's features into Video Boss.
- Draw on the video: arrows, circles, boxes and text, in seven colors and three sizes. Drag to draw, or click to place text. Each one shows for three seconds from the frame on screen; change its times in the Draw list. Bars on the timeline show when each appears.
- Click a drawing to select it, drag it to move it, and drag its ends or corners to reshape it. ⌘Z undoes, Delete removes, Esc stops drawing.
- Drawings are kept in Save clip, Split, Combine, Compress MP4, Save frame and Export frames. They turn with the video when it is rotated, and are saved in projects.
- MCP: new set_drawings tool; export, split, compress and frames accept drawings; status lists them. set_drawings won't replace drawings the agent hasn't just read, and ⌘Z undoes it.
- Rotated clips keep a 29.97 frame rate instead of becoming 30.
- Tested with real mouse events and made-up videos, comparing saved frames with what was drawn. Not tested: real game footage, more than a few drawings in one render, and the combined-queue preview, which doesn't show drawings. Not yet seen by Shane.

## 0.20.0 - 2027-01-01 (released with 0.31.0)
Video Boss is becoming the one app: features from Shosho Video Frame Capture are being rebuilt here in Swift.
- Find scenes: puts a marker at every cut in the trimmed range, with Fewer / Normal / More. Three minutes of a 1080p game scanned in about 3.5 seconds.
- Markers have a color and a note, in a list under the timeline. M adds one at the frame on screen; typing a note doesn't trigger the editing keys.
- Markers become chapters, titled with their notes, in videos saved with Save clip, Compress MP4 and Combine. Colors aren't stored in the video. Split files don't get chapters.
- Projects: open, save and save as a .videoboss file (⌘O, ⌘S, ⇧⌘S). It keeps videos, order, trims, rotation, markers, colors and notes, points to the videos instead of copying them, and can find ones that were moved or renamed. Quitting or opening another project asks about unsaved work.
- Drag the handle under the video to resize it; double-click to fit it to the window. The editor scrolls when it doesn't fit, and a render scrolls its progress bar into view.
- MCP: new find_scenes, set_markers, save_project and open_project tools; export and compress accept markers; status lists them. save_project never overwrites a file, and open_project won't replace unsaved edits.
- Fixed: Split at markers could start a part with one stray frame from the previous scene.
- Tested with every suite in `Scripts/ui_checks.sh` and `Scripts/mcp_checks.py`. Not tested: the save, open and quit dialogs, double-clicking a project in Finder (not supported yet), a real multi-hour render with chapters, and chapters in the QuickTime app itself (Apple's chapter reader sees them). Not yet seen by Shane.

## 0.19.1 - 2027-01-01 (released with 0.31.0)
- Save clip now shows the resolution it keeps, such as "Save clip (original 1080p)". It never used the Small / Good / Sharp sizes; only Compress MP4 does.
- Fixed: the recommended sizes ignored how compressed the source already was, so Good could come out bigger than the original. Small, Good and Sharp now use at most 60%, 75% and 90% of the source's own video bitrate. High-quality sources keep the same sizes as before. The Android app doesn't have this limit.
- Tested with `Scripts/ui_checks.sh preset`: real renders from a normal and a heavily compressed 10-second 1080p video came out at 480p, 720p and 1080p, each smaller than its source, and Save clip kept 1080p. The key, share, progress and MCP checks pass. Confirmed by Shane: the Save clip label and the preset sizes look good. A real two-hour compress was not checked.

## 0.19.0 - 2027-01-01
- New AI assistant panel, modelled on Plan It Coach It's: a switch, an Add button, setup steps and a status line (with last use) for the Claude app, Claude Code (Terminal), ChatGPT (Codex), Gemini CLI, Antigravity, Grok, OpenCode and other apps.
- Every AI app starts off, including ones connected before this version. Switching one off refuses its next request and stops only its jobs. The MCP switch still stops everything.
- The Add button starts the setup, as Shane asked. Add to Claude makes a small Claude extension (.mcpb) and opens it in the Claude app to confirm; the others run the AI app's own add command. Apps that already have Video Boss show "already added".
- Editing keys in Trim & Prepare: J/K/L (J or L again doubles the speed, up to 8×), I/O for the start and end, ←/→ for one frame and Shift+←/→ for ten. O keeps the frame on screen. J/K/L run through the whole video, not just the range. Keys go to a text box only while you're typing in it; clicking elsewhere or pressing Return gives them back.
- Videos can be shared between tabs: Trim / Compress in Transcript, Transcribe in Trim & Prepare, and a From another tab menu in both, listing this session's downloads, open videos and saved clips. A video sent to Trim & Prepare is now the one shown, and keeps its trim if it was already there.
- The Claude Code row offers Add to Claude Code again when it was added under the Claude app's switch, so it gets its own.
- The progress bar, percentage and Cancel for every render in Trim & Prepare are now in the Compress MP4 box, where Shane asked for them, and the status line is under Save clip.
- Fixed: compressing was limited to 500 MB, so no recommended size could be used on a long game. The limit is now 50,000 MB, and when a size can't be used the red text says why. The Android app keeps 500 MB.
- Tested with `Scripts/ui_checks.sh progress` (the bar at the smallest window size, and the sizes for a two-hour 1080p clip). Confirmed by Shane: the bar looks good. A real two-hour compress was not checked separately.
- Tested with `Scripts/ui_checks.sh share` (11 checks). Confirmed by Shane: sharing between tabs works.
- Tested with `Scripts/ui_checks.sh key` (25 checks that press each key on a made-up 29.97 fps video). Confirmed by Shane: the editing keys work. Not checked separately: variable-frame-rate video.
- Tested with `Scripts/mcp_checks.py`: jobs (263 checks; the count varies with polling), guards (77) and the new apps suite (60) pass. The Claude Code, Codex, Gemini, Antigravity and Grok buttons' code was run twice for each against a throwaway home folder and left one entry. The Claude extension's files start the helper.
- Shane installed it in the Claude app with Add to Claude, and a Claude session there read Video Boss's status.
- Not tested: the OpenCode command (not installed here; written from its docs), and a real request from the other AI apps through the new panel.

## 0.18.0 - 2026-12-23
- GameChanger (web.gc.com) game videos. yt-dlp has no GameChanger support and the videos need a signed-in account, so a Download link on gc.com opens a GameChanger window in Video Boss. You sign in there once; the window watches the video data the page loads (each video's HLS stream link and its CloudFront access cookies) and lists the game's videos with checkboxes. Download selected hands them to yt-dlp with those cookies, one after another, named after the team and date. GameChanger Sign-in… in the Download tab opens the window; Sign out clears the stored sign-in. The cookies are blanked out of the session log.
- The Download tab now runs a queue, so several videos can be downloaded in a row; clicking Download selected again for a video already downloading or waiting is skipped.
- Confirmed by Shane: a real game's Videos tab downloaded through Video Boss as a 51-minute, 1080p H.264/AAC MP4 (1.16 GB) in ~/Movies/Video Boss.
- Not yet seen by Shane: the progress row in the GameChanger window and the duplicate-click skip (added after his test; the build compiles). Not tested: several videos in one pick, a clip-only game, an expired sign-in.

## 0.17.0 - 2026-12-22
- MCP work now runs as jobs with IDs, kept on disk: export, compress, split, frames, download and transcribe. Each job has its own workspace and new folder, so agents no longer share the window's queue or overwrite each other.
- An agent can't replace the window's queue if it changed since the agent read it.
- The MCP switch is off by default. Turning it off stops agents' jobs.
- New badge: connected agents (named even behind a security wrapper), job count and what each is doing.
- Agents are told at once when Video Boss is closed. With two copies open, only one answers.
- `build_app.sh` selects full Xcode by itself; `VB_OUTPUT` builds a copy elsewhere.
- Tested with `Scripts/mcp_checks.py` (jobs and guards suites) on made-up media. Shane tested the app and approved removing 0.15.0. Agent downloads from real sites were not checked separately.

## 0.16.0 - 2026-12-21
- Added a bundled standard MCP stdio server and a local MCP toggle for AI clients. Tools inspect the live queue, add files, arrange repeated or reordered source ranges, seek, preview the assembled edit, export, transcribe and read timed subtitles.
- Tested locally: signed build, MCP handshake and tool discovery, two noncontiguous clips from one source, rejection of an out-of-range edit while preserving the queue, MP4 export, timeline preview command, transcription and SRT retrieval for a tone-only clip and a synthetic spoken sentence. The merged 0.16.0 build exported a rotated 2.5-second, 240 × 320 MP4 with audio from two noncontiguous source ranges. The test preview is open for Shane. Other AI client integrations still need review.

## 0.15.0 - 2026-12-14
- Rotate in Trim & Prepare: two buttons beside Save frame turn the selected video 90° anticlockwise or clockwise (the angle shows next to them). The preview turns, and the turn is applied to Save clip, Split at markers, Combine, Compress and Export frames / Save frame. Each queued video keeps its own rotation, so Apply-to-all batches honour it.
- Confirmed by Shane: rotate works.

## 0.14.1 - 2026-12-12
- First public release: the repository is public (Shane approved 2026-12-12), so Check for Updates can see releases.
- Tested here: self-update for real. A running 0.13.0 build clicked Check for Updates, showed "Install Video Boss 0.14.1", installed it (the old app went to the Trash, the new one is signed), relaunched, and now shows v0.14.1 and "Video Boss is up to date". The installed app's binary matches the release download. Confirmed by Shane: the update works.
- Preparing the public release: GPLv3 LICENSE; README rewritten for people installing or building the app; whisper-cli is now built from whisper.cpp's official v1.9.2 source (checked by SHA-256, Scripts/build_whisper.sh) instead of being copied from another local project, so anyone can build Video Boss from this repository.
- Tested here: the build compiled whisper-cli from source (about 45 s), it links only macOS's own libraries, and it transcribed 30 s of the All-In episode correctly.

## 0.14.0 - 2026-12-12
- Confirmed by Shane: podcast web pages work. The no-caption fallback is in this release but hasn't been tried with a no-caption video that has speech.
- Podcast web pages: paste a podcast's own web page (Libsyn, Buzzsprout, Podbean, show websites and so on) into the Transcript tab. An episode page is read for its audio file (the tag pages use for sharing on X and Facebook, or the page's player) and transcribed like a Spotify or Apple link. A show page lists the show's episodes from its RSS feed with dates and a filter box; click Transcribe on one. Pages with neither go to the video route (captions, then Whisper) as before.
- Plain http:// podcast addresses (pages, feeds, audio and redirects) are now asked for over https, because macOS blocks plain http in apps.
- Tested here: the All-In episode page Shane sent gave its MP3 (122 MB), saved as "All-In with Chamath, Jason, Sacks & Friedberg - Anthropic Captures Washington….mp3"; the All-In show page listed 450 episodes, and filtering "crowdstrike" left 2; a Buzzsprout show page (The Cal Newport Show) listed 476 episodes; Vimeo and TED pages were correctly left to the video route.
- Transcript from a link now works for videos with no captions: when a link has none, Video Boss downloads just the audio with yt-dlp (M4A when offered) into ~/Movies/Video Boss and transcribes it with Whisper on this Mac. A transcript with no words now says "no speech found (only music or sounds)".
- Tested here: YouTube "TEST VIDEO" (18 s, no captions of any kind): the app found no captions, saved TEST VIDEO.m4a (286 KB) and ran Whisper. The clip is only beeps, so there were no words, which is correct. Running it a second time reused the saved audio file (no duplicate) and showed the new message. Not tested: a no-caption video with real speech, and non-YouTube sites.

## 0.13.0 - 2026-12-12
- Podcasts in the Transcript tab: paste a Spotify or Apple Podcasts episode link (or a direct .mp3/.m4a link) and Get transcript. Video Boss finds the episode's public audio, saves it as "Show - Episode.mp3" in ~/Movies/Video Boss with a progress bar, then transcribes it with Whisper on this Mac. Spotify audio is DRM-protected, so for Spotify it reads the episode title (oEmbed) and show name from Spotify's page, finds the show's public RSS feed in Apple's podcast directory and picks the episode by exact title (nearest release date if titles repeat). Apple links use Apple's lookup, or the feed for episodes older than the latest 200. Show links and Spotify-only shows get a clear message.
- Tested here: a Huberman Lab episode by Spotify link and by Apple link both resolved to the same MP3; the feed match also works by title alone; in the app, the Spotify link downloaded the 42 MB episode and Whisper (Standard) produced a 6,304-word transcript in about 2½ minutes. Confirmed by Shane: podcast links transcribe. Not tested: a Spotify-only show, an Apple episode older than the latest 200, direct audio links.

## 0.12.0 - 2026-12-12
- Share… (the macOS share sheet: AirDrop, Messages, Mail and so on): Download tab shares the saved video; Trim & Prepare shares everything the last action saved (clips, compressed files, frame folders, a whole batch); Transcript shares the transcript text.
- Tested here: build; in the app, Share… stays greyed out until a download finishes, then becomes active. Confirmed by Shane: Share works.

## 0.11.0 - 2026-12-12
- Confirmed by Shane: Check for Updates / Update Downloader and the bundled helpers work. Not yet tested: installing a new Video Boss through self-update (needs the repo public with a newer release), and running on a Mac without Homebrew.
- Self-contained: ffmpeg 9.1 (static, Martin Riedl's build), deno 2.9.9 and yt-dlp 2026.12.06 are now bundled in Contents/Helpers next to whisper-cli. Scripts/fetch_tools.sh downloads them pinned by version and SHA-256 into build/vendor (not in Git); build_app.sh copies and signs them. The app no longer looks in Homebrew at all, and child processes get only the bundled helpers on PATH. License notices (ffmpeg is GPLv3) are in Contents/Resources/Licenses. The app is now 185 MB.
- Tested here: checksums matched each project's published checksum; with Homebrew off the PATH, bundled yt-dlp found bundled ffmpeg 9.1 and deno 2.9.9 and solved YouTube's challenge; bundled ffmpeg encoded H.264 with libx264; in the app, with the updated copy set aside, a download of the zoo video used Contents/Helpers/yt-dlp and saved fine. The yt-dlp label now says "checking…" while the first check runs (about 8 s). Not tested: on a Mac without Homebrew.
- Update Downloader (Download tab): installs the latest yt-dlp standalone (yt-dlp_macos) from yt-dlp's GitHub releases into ~/Library/Application Support/Video Boss/bin after checking it against the release's SHA2-256SUMS and test-running it; the app then prefers it over Homebrew's. Shows the yt-dlp version in use. Also checks for a newer Video Boss.
- Check for Updates button, always in the header: one click brings yt-dlp up to date and checks GitHub for a newer Video Boss; the result shows next to it, and an "Install Video Boss x" button appears when one is available. Clicked here in the app: it took about 25 seconds and showed "yt-dlp is up to date (2026.12.06) · No Video Boss release published yet".
- App self-update: checks this repo's latest GitHub release quietly at launch; when its version.json has a higher versionCode, an "Update to x" button appears in the header. It downloads the zip, verifies SHA-256 and the code signature, moves the old app to the Trash, puts the new one in its place and relaunches.
- release.sh: builds, zips, writes version.json and publishes GitHub release v<version> with notes from CHANGELOG.
- Tested here: build, release.sh syntax and notes extraction. The yt-dlp updater code ran for real: it installed yt-dlp 2026.12.06 (Homebrew had 2026.11.23) after the checksum check, the app now finds it first, a second run said "up to date", and the zoo video downloaded with it as H.264/AAC MP4. Not tested: clicking the button in the app and the app self-update, which can't work until the repo is public (the release API answers 404 while it's private).

## 0.10.0 - 2026-12-12
- Transcript from a link (captions): paste a link and Get transcript to get the video's own captions as text without downloading it. YouTube uses a direct request first, then falls back to yt-dlp; other sites use yt-dlp (English first, then any language). Human-written English is preferred over auto-generated. Timestamps toggle, Copy, Export TXT/SRT work for both captions and Whisper. Ported from the Android app.
- Tested here: VTT/SRT/JSON3 parsing, rolling-caption dedupe, entity cleanup, track picking; "Me at the zoo" returned 6 lines via YouTube direct, and the yt-dlp fallback arguments wrote en.json3 which parsed to the same 6 lines. Confirmed by Shane: transcript from a link works. Not specifically tested: non-YouTube sites.

## 0.9.0 - 2026-12-12
- Batch: "Apply to all N videos" in the queue makes Save clip, Compress and Export frames run on every queued video one after another, each with its own trim range. Each video shows its result (✓ file or ✗ reason) in the queue; a failure doesn't stop the rest; Cancel stops the batch; one progress bar covers the whole batch. A chosen Compress recommendation applies to each video at its own size and never upscales a smaller video.
- Tested here with the 1080p test video (trim 5–9 s), the zoo clip (1–4 s) and a broken file: all three actions gave 2 done / 1 failed ("Cannot Open"); clips were 4.0 s and 3.0 s; Good tier compressed the 1080p to 1280×720 (1.04 MB of 1.2) and kept the zoo clip at 320×240; frames were taken only inside each trim. Confirmed by Shane: batch mode works.

## 0.8.0 - 2026-12-12
- Export frames (Trim & Prepare): samples frames inside the trimmed range as PNG or JPEG images into a new folder ("name frames <fps>fps"), files named "name 0001 HH-MM-SS.s.ext" by source time. Presets Tiny / Balanced / Detailed / Motion and editable frames per second, max side and JPEG quality (2–31, JPEG only) from the Android app; 5,000-frame cap. Shane chose images instead of the Android app's PDFs, so no PDF output on Mac.
- Full quality (Export frames): every frame at the video's own resolution, Max side ignored; PNG lossless, JPEG at best quality (2). The summary shows the output resolution and a rough total size. Tested here: 1920×1080 PNGs from the 1080p test video.
- Save frame: saves the exact frame under the playhead at full resolution as PNG or JPEG ("name frame HH-MM-SS.ss.ext").
- Tested here on the 1080p test video: 0.5 fps PNG from 2.5–10 s gave 4 images at 1280×720; 2 fps JPEG from 2.5–5 s gave 5; Save frame at 4.5 s gave a 1920×1080 PNG whose burned-in clock reads 00:00:04.500. Confirmed by Shane: Export frames, Full quality and Save frame all work.

## 0.7.0 - 2026-12-12
- Compress recommendations: Small (480p24), Good (720p30) and Sharp (1080p30) buttons show the MB each needs for the current trim so H.264 stays clean (0.08 bits per pixel per frame); clicking one sets the target and encodes exactly that size/frame rate. Tiers above the source are hidden; a source smaller than all tiers gets one Original tier. Targets follow trim and audio changes. A typed target below Small shows a warning.
- Tested here on the 30 s 1080p30 test video: Small 3.4 MB target -> 3.12 MB at 854×480 24 fps; Good 8.9 -> 8.20 MB at 1280×720 30 fps; Sharp 19.6 -> 18.03 MB at 1920×1080 30 fps. Confirmed by Shane: the recommendation buttons work.

## 0.6.0 - 2026-12-12
- Compress MP4 (Trim & Prepare): shrinks the trimmed range to an editable MB target (default 9.5). Auto picks resolution and frame rate (lowers frame rate before resolution, never upscales); Manual sets longest side and an FPS cap that never raises the source rate; optional mono audio. Same planner and libx264 settings as the Android app. Needs ffmpeg (Homebrew).
- Tested here on a 30 s 1080p30 test video: 2 MB target gave 1.82 MB (960×540, 15 fps), 9.5 MB target gave 8.76 MB (1280×720, 30 fps), both with mono AAC. Confirmed by Shane: Compress works (tested with the 1080p test video).

## 0.5.0 - 2026-12-12
- Combine: joins every queued video in queue order, each cut to its own trim range, into one MP4. Mixed sizes/orientations are scaled to fit the first video's frame with black bars; videos without sound stay silent. Queue can be reordered by dragging or Move up/down.
- Split at markers: Add marker (M) at the playhead, markers shown on the strip (click to jump, right-click to remove), Split saves one MP4 per section inside the trim range as "name part N.mp4". Markers within 0.1 s of a cut are ignored.
- Tested here: combining a 320×240 clip, a 360×640 upright clip and a silent 1280×720 clip gave a 10.0 s 320×240 MP4 with correct framing and audio; split boundary math. Confirmed by Shane: Combine and Split both work.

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
