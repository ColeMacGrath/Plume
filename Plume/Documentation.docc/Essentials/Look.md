# Look

What Plume looks like, with the exact values from the approved designs.

## Overview

The pictures in `Design/` are approved. They were made as web pages at 1440 by 900 points, with a 1320 by 816 window, so treat the values as
the starting point and real glass as the goal. Sites, names and wallpaper in them are made up. Design/measurements has every other value.

| Picture | Shows |
|---|---|
| `01`, `02` | Start page, dark and light. `01` shows the shelf magnified |
| `03`, `04`, `05` | Three moments of the genie |
| `06` | Start page with the sidebar hidden |
| `07`, `08` | A website with the sidebar, dark and light |
| `09` | A website filling the window |
| `10` | The sidebar sliding over the page |
| `11` | The command bar |

### Values

In code these live only in `General Views/Theme.swift`.

| Part | Dark | Light |
|---|---|---|
| Text | white | `#0D2229` |
| Secondary text | white 76% | `#0D2229` 76% |
| Pinned, not open | white 62% | `#0D2229` 64% |
| Sidebar tint over the blur | `#11171E` 66% | `#F6F9F9` 64% |
| Sidebar tint when it floats | at least 80% | at least 80% |
| Start page tint over the desktop | `#061218` 30% | white 26% |
| Selected row | white 15% | `#0D2229` 10% |
| Thin line | white 20% | `#0D2229` 16% |
| Command bar | `#0F161C` 84% | `#FAFDFD` 88% |

- **Window:** corner radius 18. **Sidebar:** 248 wide. Floating: 10 from the edges, radius 16.
- **Rows:** 32 high, radius 8, text 14. Medium weight when open, semibold when selected, regular when not open. Nested rows start 16 further in.
- **Site icons in rows:** 18, radius 5. **Address field:** 36 high, radius 10. **Space name:** 22 bold.
- **Page color in the sidebar:** the site's color over the tint, 22% in dark and 15% in light.
- **Start page:** column 748 wide, name 62 bold, date 16 medium, search bar 56 high with radius 28.
- **Edge zone for the hidden sidebar:** 18 wide.
- **Command bar:** 640 wide, 168 from the top, radius 22. Text 14 or larger everywhere.

### The app icon

`Plume/Resources/Plume.icon` is the only copy the app uses. Open it with Icon Composer, which comes with Xcode.

- Two shapes: the light, and a pane of glass over its right half. Every version keeps both, in the same place.
- Default and dark use color. Clear and tinted both come from the version Icon Composer calls mono, with its own grays: the light goes from white to 86%, the
  pane from 72% to 50%, and the pane is less see-through (40% instead of 60%). Without them the pane almost disappears.
- After a change, look at all six versions in the drawing styles of macOS 26 and 27, down to 16 points.

### Motion

- **Shelf:** icons rest at 62 with gaps of 14 and grow to 108 under the pointer. The growth falls off as cosine squared over 176 points.
  Position follows the pointer with a 28 ms time constant, size with 55 ms. The icon under the pointer stays under it, so clicks go to the
  icon the pointer is over, not the one it started on. Corner radius is 28% of the size.
- **Genie:** 520 ms. The top edge travels during the first 62% and the bottom edge during the last 70%, both easing. The sides narrow
  toward the icon. The icon fades into the sheet at the start. Going back plays it in reverse. At any moment it can turn around from where it is.
  A bounce on arrival is possible and off. These are the approved numbers from the picture. The owner hasn't tuned them by hand yet: `Lab` has the sliders.
- **Genie, the parts nobody should notice:** the sheet stands ready for 50 ms before it moves. The live page takes over with a fade of 0.12 s, which shows nothing when
  the page still looks like its picture, and softens it when it doesn't.
- **Genie without a picture:** the sheet has the site's color with its icon in the middle, and waits for the page after arriving, for at most 3 seconds.
- **Genie with Reduce Motion:** nothing travels. The page fades in and out in 0.2 s.
- **Sidebar:** about 0.42 s with a light spring.
- Motion explains where things come from and go. It can be interrupted, never blocks input, and never runs at rest.

### Always check

- Light and dark, over a busy, a very bright and a very dark wallpaper. Text keeps a contrast of at least 4.5 to 1.
- Reduce Motion: pages and panels appear without travel. Reduce Transparency: solid backgrounds.
- Every control works from the keyboard, shows its focus and has a VoiceOver name.
- Small window, very large window, full screen, and a long tab title.
- Compare with the picture side by side. "Close enough" is not a result: name the differences.
- Haptics and sounds support an action. They never decorate.
