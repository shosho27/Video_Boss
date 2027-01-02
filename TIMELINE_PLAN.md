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

## Step 3: animation
- In and Out are set separately, each with a style, direction, time and easing. Can be turned off for one item or all.
- Draw on is the default: arrows, circles and boxes are drawn stroke by stroke like a coach on a whiteboard; text writes in from the left.
- Other styles: Fade, Slide (top, bottom, left, right), Overshoot and Bounce (In only). Everything eases in and out.
- Ramps on the ends of a band show the in and out times and can be dragged.
- Still to decide: half a second each (suggested), or Shane's first idea of one second each with 4-second freezes.

Steps 2 and 3 must work in saved videos, projects and the MCP too.
