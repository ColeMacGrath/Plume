# Look

What Plume looks like, with the exact values from the approved designs.

## Overview

Use the running app and its theme values as the reference. The original designs used a 1320 by 816 point window on a 1440 by 900 point display. Their scene numbers below identify what to reproduce with offline fixtures. No private mockups are required.

For a visible change, capture the same scene before and after in light and dark. Compare the alignment of text baselines, spacing, hierarchy, contrast over busy backgrounds, focus ring, hover and pressed states. Check a narrow window and longer Spanish labels. Preserve the native materials and continuity of movement. With reduced motion or transparency, check the end state, legibility and keyboard path. Keep the captures in the private task folder described in <doc:Maintenance>.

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
| Active fixed sidebar and start page glass tint | `#11171E` 66% | `#F6F9F9` 64% |
| Sidebar tint when it floats | at least 80% | at least 80% |
| Selected row | white 15% | `#0D2229` 10% |
| Thin line | white 20% | `#0D2229` 16% |
| Command bar | `#0F161C` 84% | `#FAFDFD` 88% |

- **Window:** corner radius 18. **Sidebar:** 248 wide. Floating: 10 from the edges, radius 16.
- **Rows:** 32 high, radius 8, text 14. Medium weight when open, semibold when selected, regular when not open. Nested rows start 16 further in.
- **Site icons in rows:** 18, radius 5. **Address field:** 36 high, radius 10. **Space name:** 22 bold.
- **Page color in the sidebar:** the site's bounded theme color over the tint, 22% in dark and 15% in light. Omit it while answering a question, with increased contrast or reduced transparency, and in inactive windows. Use steady colors with Reduce Motion.
- **Start page:** column 748 wide, name 62 bold, date 16 medium, search bar 56 high with radius 28.
- **Edge zone for the hidden sidebar:** 18 points wide with a 35 ms pause. The overlay has a stronger 82% tint.
- **Command bar:** 640 wide, 168 from the top, radius 22. Text 14 or larger everywhere.

### Surfaces

Tried in step 1.3: open `Lab` and choose "1.3 Smoked glass & start page". The tables show the lowest contrast in sampled background areas over a busy, a very bright and a very dark wallpaper, measured on pictures of the real screen. Text needs 4.5 to 1.

| Sidebar | Text, dark and light | Secondary text | Pinned, not open | Close to `07` and `08`? |
|---|---|---|---|---|
| `glassEffect(.regular)` | 8.5, 5.9 | 5.7, **3.9** | **4.4**, **3.1** | The closest: soft shapes of the wallpaper show |
| `NSGlassEffectView`, `.regular` | 8.5, 5.7 | 5.7, **3.8** | **4.4**, **3.0** | The same |
| `NSVisualEffectView`, `.sidebar` | 11.4, 11.2 | 7.3, 6.0 | 5.5, **4.3** | No. A trace of color in dark, one flat color in light |
| `NSVisualEffectView`, `.underWindowBackground` | 11.3, 11.3 | 7.3, 6.0 | 5.5, **4.3** | No, the same |
| `NSVisualEffectView`, `.hudWindow` | 8.2, 8.7 | 5.6, 5.1 | **4.3**, **3.8** | A little color, no shapes |
| SwiftUI `.regularMaterial` | 9.7, 9.2 | 6.4, 5.3 | 4.9, **3.9** | A little color, no shapes |

| Start page | Text on the bare surface, dark and light | Close to `01` and `02`? |
|---|---|---|
| `glassEffect(.clear)` | **2.0**, **2.7** | The closest. Shapes stay almost sharp, and bend at the edges of the glass, which the design doesn't have |
| `NSGlassEffectView`, `.clear` | **2.0**, **2.6** | The same |
| Tint only | **2.0**, **1.8** | Close, with a perfectly sharp desktop |
| `NSVisualEffectView`, `.fullScreenUI` | 5.5, 6.1 | Large soft colors, no shapes |
| SwiftUI `.ultraThinMaterial` | **4.45**, 4.7 | Large soft colors, no shapes |
| `NSVisualEffectView`, `.underWindowBackground` | 10.5, 11.7 | No. A hint of color in dark, one flat gray in light |

- **The trade-off:** what looks like the design is hard to read over the opposite wallpaper, and what is always readable hides the desktop.
- **Pinned tabs that aren't open** miss 4.5 in light on every surface with the approved 64%: `.sidebar` and `.underWindowBackground` need 66%, SwiftUI's material 70%, `.hudWindow` 71%, Liquid Glass 84% to 86%. In dark, with 62%, `.hudWindow` needs 65% and Liquid Glass 63%.
- **A clear start page** needs a stronger tint to keep its text readable over the three test wallpapers: 58% in dark and 53% in light, instead of 30% and 26%.
- **What Apple says.** Sidebars: Liquid Glass, with the regular style where there is much text, or the `.sidebar` material. App backgrounds: standard materials, not Liquid Glass. Materials are to be chosen by purpose, not by the color they give. `.underWindowBackground` is meant for looking through
  the back of a window, which is what the start page does. `.fullScreenUI` is meant for full-screen modal interfaces, so using it here goes against its purpose.
- **Readable tint** in Lab keeps the desktop visible. On the bare surface, tint alone gave 4.70 in dark and 4.75 in light. AppKit clear glass gave 4.68 and 5.66, and SwiftUI clear glass gave 4.68 and 5.86.
- **Search field.** With that tint alone, the design’s translucent field still fell to 3.82 in dark and 4.41 in light. Readable tint now gives the field a solid fill. Samples inside the field gave 14.74 in dark and 13.74 in light across all six options and three wallpapers.
- **Settings.** Use a stable, labeled Mac toolbar, the shared coast artwork on General, grouped controls and a glass space label where permissions depend on the profile. Keep that label opaque with reduced transparency or increased contrast.
- **Sidebar header.** Keep the space name and Close tab. Pinning belongs in the row menu and Tabs menu. Keep awake stays in Tabs.
- **Sidebar footer.** Show New tab without the shortcut hint. Keep split actions in the Tabs menu, tab menus and group headers. Leave the Downloads button out until the list has an entry. On arrival, show a brief stationary notice at the lower leading corner of the active window, regardless of sidebar visibility.
- **Chosen surfaces.** The sidebar uses regular Liquid Glass with muted ink at 70% or above in dark and 90% in light. The waves in the designs represent whatever is behind the window. Never draw them into the app.
- **Start page.** The start controls use the same regular Liquid Glass, tint and square edges as the fixed sidebar. This larger surface is specific to the start page. Keep the website area free of glass while browsing. The title above the shelf sits directly on the same frosted surface as the date. Check its contrast over both dark and bright patterns while moving across the pins. A single plate of Clear Liquid Glass holds the shelf below a solid search field. Narrow windows page the pins in smaller groups.
- **Accessibility.** Increase Contrast and Reduce Transparency give the start page a solid background. The start page, shelf and sidebar also go solid in inactive windows.

### Checking the glass

The active fixed sidebar uses the same regular Liquid Glass and tint as the Lab sample in both appearances. A tint's opacity controls the color added to the material. The system also blurs and blends what is behind the window.

Compare the running window over a patterned background and a plain one. A screenshot of just the window can flatten the material to one color. For a comparison, place a separate opaque window with a synthetic pattern behind the browser. Keep the browser active. Check that nothing overlaps the sidebar and capture only that rectangle from the display. Keep all pictures local.

### Native windows and questions

A standard question has up to 352 points for its content and margins. Website messages get up to 400 points. Only the untrusted message scrolls beyond 104 points at ordinary window sizes. Its source and the response buttons stay in view. Narrow windows can scroll the whole question as a fallback. Use a system button menu for location duration, with no default grant. macOS renders its menu surface.

``Theme`` supplies dimensions, colors and typography. The ordinary window starts at 1320 by 816 points when the system has no saved placement. A 760 by 480 minimum leaves room for a 248-point sidebar and the current question. macOS owns the corner shape. In both sidebar modes, ``SidebarWindowButtons`` centers AppKit’s standard window buttons on the same line as Back, Forward and the sidebar toggle. The buttons target the window they belong to. Drag the space beside them to move the window.

``QuestionHeading`` separates a browser-owned symbol, title and verified host from message text. ``QuestionCard`` uses regular Liquid Glass over clear backing like the download notice, with a fine rim and capsule buttons aligned to the leading edge. The verified host is monospaced. Full-screen glass uses the overlay sidebar tint to keep the host readable over moving video. Site information has a single solid area under the permission controls and an exposed native glass rim. Keep labels and messages directly on the card without individual fills. Permission explanations and website messages use medium-weight body text. Short cards fit their contents. A tall card scrolls within the available height, keeping its controls reachable. An inactive window, Reduce Transparency or increased contrast makes the entire card solid. A shielded question opens from a narrow lip into a single rounded surface over 170 ms. The backdrop fades for 100 ms. The buttons stay in their final positions and become available after opening. Dismissal removes the contents immediately and contracts empty glass for 120 ms. The input shield remains for 180 ms after dismissal. VoiceOver, reduced effects, higher contrast and inactive windows skip the movement. The address field and the sidebar notices for missed history and WebKit updates have solid fills for readable text over any wallpaper. The sidebar uses a solid surface when the window is inactive, Reduce Transparency is on or contrast is increased. Reduced Motion suppresses the animated highlight.

In Lab, press Option-Command-R for Readable tint, Option-Command-P for Page tint or Option-Command-T for Reduce Transparency. Each shortcut works when its switch is visible.

### The app icon

`Plume/Resources/Plume.icon` is the only copy the app uses. Open it with Icon Composer, which comes with Xcode.

- Two shapes: the light, and a pane of glass over its right half. Every version keeps both, in the same place.
- Default and dark use color. Clear and tinted both come from the version Icon Composer calls mono, with its own grays: the light goes from white to 86%, the
  pane from 72% to 50%, and the pane is less see-through (40% instead of 60%). Without them the pane almost disappears.
- After a change, look at all six versions in the drawing styles of macOS 26 and 27, down to 16 points.

### Motion

- **Shelf:** icons rest at 62 points with gaps of 14 and grow to 70 by default under the pointer or keyboard focus. The growth falls off as cosine squared over 176 points.
  The browser follows the local pointer with a short animation on entry and exit. In Lab, position follows the pointer with a 28 ms time constant, size with 55 ms. The icon under the pointer stays under it, so clicks go to the
  icon under the pointer on release. Draw the site image or initial directly over the shared glass plate. The standard plate is 76 points high. Each standard logo fits a 42-point square at rest and up to 56 points on hover. The Settings size and magnification choices adjust targets, plate height and icon paging together. Keep the full target and a separate keyboard focus ring. With Reduce Motion on, icons stay at their configured resting size. The label clears both the icon and the plate by at least 10 points.
  In Lab’s interactive shelf, Largest icon ranges from 62 to 140 points. Reset returns it to 70. The original 108-point peak remains available for comparison with the static material samples.
- **Genie:** 520 ms. The top edge travels during the first 62% and the bottom edge during the last 70%, both easing. The sides narrow
  toward the icon. The icon fades into the sheet at the start. Going back plays it in reverse. At any moment it can turn around from where it is.
  The optional bounce is confined to Lab. These are the approved numbers from the picture. The app uses the approved defaults. Lab has the sliders.
- **Handoff to a page.** The browser starts the load with the flight. The last sheet fades for 100 ms. If there is no eligible image the sheet uses the pin’s color and icon. Reduce Motion skips the sheet.
- **Sidebar:** A 0.30 s spring for the left edge and an eased slide of the same duration for the sidebar button and Command-S. Only a pointer reveal waits for the edge pause. The page reflows as the fixed column moves. Hover slides over an unchanged page. Reduce Motion applies the final width immediately.
- Motion explains where things come from and go. It can be interrupted, never blocks input, and never runs at rest.

### Reading decisions

The requester and embedding site each have their own line. Long requesting domains wrap inside the question without adding visible hyphens. VoiceOver receives the original host. Tab alert questions also wrap the full authority in the shared heading and use stable-width digits for their budget. Put the safest response first with preferred initial focus. The control for revoking access stays beside the indicators or wraps below them. When New tab needs more room in another language, its visible shortcut yields to the full label. The keyboard shortcut remains active.

### Always check

- Light and dark, over a busy, a very bright and a very dark wallpaper. Text keeps a contrast of at least 4.5 to 1.
- Reduce Motion: pages and panels appear without travel. Reduce Transparency: solid backgrounds.
- Every control works from the keyboard, shows its focus and has a VoiceOver name.
- Small window, very large window, full screen, and a long tab title.
- Compare with the picture side by side. "Close enough" is not a result: name the differences.
- Haptics and sounds support an action. They never decorate.

### Tactile feedback

An accepted tab drop gets one system alignment tap. A pinch into the grid can tap once when it first reaches halfway. Spreading out can tap as soon as the highlighted card would open on release. Reversing and crossing again within either gesture stays quiet. Keyboard switching, page changes and programmatic layout changes never request feedback. Hardware and system settings decide whether a tap is felt.
