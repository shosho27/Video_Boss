# Timeline, floating panel and animation plan

Agreed with Shane on 2027-01-02. Three steps, stopping after each so he can try it on a real game. The layout idea came from
another editor he uses; the design here is Video Boss's own.

## Step 1: timeline and toolbar
- One row each for text, boxes, circles and arrows, above the video row. Each band has its kind's icon and color.
- A freeze is its own piece in the video row and takes up its real length, so everything after it moves over. Drag its edge to change the length.
- Drag a band to move it, or its end to change how long it shows. A new band is as wide as its freeze.
- Zoomed out, a small "Freeze" flag sits above the video row, because a 3-second freeze in a full game is about a pixel wide.
  Flags close together become one, such as "3 freezes". Clicking a flag zooms in to where the freeze can be dragged.
- The drawing tools sit beside the zoom buttons, right above the timeline.
- The key instructions move to Help > Keyboard Shortcuts.
- Fix: a freeze made by a new drawing doesn't hold drawings that were already on that frame.

## Step 2: floating panel
- Opened and closed with H (Command-H is the Mac's own Hide). Floats, remembers its place, docks at the right edge.
- Holds the marker, drawing and freeze lists, and the settings of whatever is selected.
- Size, thickness, rotation and time each get a slider and a number box.
- A color palette: click a swatch to use it, change a swatch to any color, and it stays.

## Step 3: animation (built in 0.28.0, waiting for Shane to try it)
- In and Out are set separately, each with a style, direction, time and easing. Can be turned off for one item or all.
- Draw on is the default: arrows, circles and boxes are drawn stroke by stroke like a coach on a whiteboard; text writes in from the left.
- Other styles: Fade, Slide (top, bottom, left, right), Overshoot and Bounce (In only). Everything eases in and out.
- Ramps on the ends of a band show the in and out times and can be dragged.
- Starts at half a second each, which can be changed in the panel and is remembered. Shane can still choose Shane's first idea of one second each with 4-second freezes.

## Step 4: razor (built in 0.29.0, waiting for Shane to try it)
- A Razor tool in the toolbar cuts the video into pieces on the timeline. Click a piece to select it.
- Delete removes it and closes the gap. Option-Delete removes it and leaves the gap.
- After a second cut, the piece between the two cuts is selected by itself, so ⌘K, ⌘K, Delete takes it out and closes the gap.
- ⌘K cuts at the playhead, and C picks the Razor, as in Adobe Premiere.
- Rule from Shane: wherever Premiere has a shortcut for something, use the same one. Exception for now: in Premiere plain Delete leaves the gap and Shift-Delete closes it; Shane asked for Delete to close it and Option-Delete to leave it.
- A gap plays black and silent (Claude's choice, Shane hasn't confirmed it).
- What sits on a removed piece (drawings, freezes, markers, captions) goes out of sight with it and comes back with undo. What follows moves up. A voiceover that starts on it starts at the cut.

Steps 2 to 4 must work in saved videos, projects and the MCP too.
