# Look

Design tokens, native materials and interaction checks for Plume.

## Overview

Use the running app and its theme values as the reference. Capture each affected state before and after a change in both appearances. Compare text baselines, spacing, hierarchy, contrast, focus rings and pointer feedback. Repeat with a narrow window, longer Spanish labels, Reduce Motion and Reduce Transparency. Keep captures in the private task folder described in <doc:Maintenance>.

Reproduce these states with offline fixtures.

- Open the start page, focus a pin and move the pointer across the shelf.
- Check the beginning, middle and end of the transition between a pin and its page. Reverse it mid-flight.
- Compare a document with the sidebar fixed, hidden and temporarily visible over the page.
- Open the command bar and move through results using the keyboard.

### Values

In code these live only in `General Views/Theme.swift`.

| Part | Dark | Light |
|---|---|---|
| Text | white | `#0D2229` |
| Secondary text | white 76% | `#0D2229` 90% |
| Pinned, not open | white 70% | `#0D2229` 90% |
| Main action, with a white label | `#056169` | `#056169` |
| Glass tint of the active fixed sidebar and anything over a page | `#11171E` 66% | `#F6F9F9` 64% |
| Tint of the start page over the blurred wallpaper | `#11171E` 10% | `#F6F9F9` 10% |
| Shade behind the words of the start page | black 30% | white 30% |
| Sidebar tint when it floats | at least 80% | at least 80% |
| Selected row | white 15% | `#0D2229` 10% |
| Thin line | white 20% | `#0D2229` 16% |
| Command bar | `#0F161C` 84% | `#FAFDFD` 88% |

- **Window:** corner radius 18. **Sidebar:** 248 wide by default and 208 to 360 by dragging. Icons only: 76. Floating: 10 from the edges, radius 16.
- **Rows:** 34 high, or 44 with a call and its second line, radius 11, text 14. Medium weight when selected, otherwise regular. Nested rows start 16 further in.
- **Pin tiles:** 46 high, 7 apart, icons 21. Three, four or five columns follow the width. A pin with a call or in a split view takes a whole line, so its controls and name fit.
- **Icons only:** 46 × 38 targets, 2 apart. Icons stand bare on the glass. Only the selected and hovered ones have a fill. Color tells an open pin from a closed one. A dot joins it only with Differentiate Without Color.
- **Close badge:** a 20-point circle over the top left edge of an open tile or icon, after a short rest. It hangs out 6 points from a tile, or 4 and 2 from an icon, always less than the space to the next one. The bell keeps the right corner.
- **Site icons in rows:** 18, radius 5. **Address card:** 52 high, with the page’s title over its verified site and a 2-point accent outline while it has the keyboard. **Space name:** small, muted and above the pins. It opens a popover with the spaces.
- **Page color in the sidebar:** the site's bounded theme color over the tint, 22% in dark and 15% in light. Omit it while answering a question, with increased contrast or reduced transparency, and in inactive windows. Use steady colors with Reduce Motion.
- **Start page:** column 748 wide, clock 112 thin, date 16 medium, 46 between the date and the search bar, search bar 56 high with radius 28. The clock shrinks with a small window.
- **Edge zone for the hidden sidebar:** 18 points wide with a 35 ms pause. The overlay has a stronger 82% tint.
- **Command bar:** 640 wide, 168 from the top, radius 22. Text 14 or larger everywhere.

### Surfaces

Compare the sidebar and start page against the same synthetic backgrounds. Check primary and secondary text, closed pins and the search field separately. Aim for at least 4.5:1 contrast for ordinary text in both appearances. With increased contrast, secondary text uses full ink. Mark a main action with `prominent()`. It uses Plume’s own color, because white on the Mac’s accent color can fall to 3:1. The Mac removes that color in an inactive window, so the label gives up its white there and is dimmed like the label of any other glass button. Check the solid search field independently of the surrounding glass.

- **Settings.** Use a stable, labeled Mac toolbar, the feather of the app icon beside Plume’s name on General, grouped controls and a glass space label where permissions depend on the profile. Keep that label opaque with reduced transparency or increased contrast.
- **Default pages.** Vane, a small feather with a face, appears only where something happened or there is nothing to show: a failed page, a warning, a finished sign-in, locked private tabs, an empty library. Settings and About use the feather of the app icon, without a face. Drawings use the paints in ``SketchPaint``, one idea each, and never repeat the words below them. A playful heading is fine for a harmless problem if the next sentence names it plainly. Warnings about safety keep a plain heading.
- **Sidebar header.** Keep the space name. The selected row always shows its close button. Tiles and icons use the close badge. Pinning belongs in the row menu and Tabs menu. Keep awake stays in Tabs.
- **Sidebar footer.** Show New tab without the shortcut hint. Keep split actions in the Tabs menu, tab menus and group headers. Leave the Downloads button out until the list has an entry. On arrival, show a brief stationary notice at the lower leading corner of the active window, regardless of sidebar visibility.
- **Icons only.** Back and Forward share the line under the window buttons. The bottom pairs Hide Sidebar with New tab. Downloads joins the space’s initial while it has entries, with the same progress ring. A warning that needs words becomes one symbol that opens the full panel.
- **Chosen surfaces.** The sidebar uses regular Liquid Glass with muted ink at 70% or above in dark and 90% in light. Let the material show the actual background behind the window.
- **Start page.** The wallpaper shows through as clearly as readable text allows: a strong blur, a 10% tint and a soft shade only behind the words. Regular Liquid Glass was compared at this size and either blurred too little or darkened too much. On iPhone and iPad `SpaceMesh` stands in for the wallpaper with a still light in the color of the space. This surface is specific to the start page. Keep the website area free of glass while browsing. Clock, date and pin titles sit directly on it. Check their contrast over both dark and bright patterns while moving across the pins. A single plate of Clear Liquid Glass holds the shelf below a solid search field. Narrow windows page the pins in smaller groups.
- **Accessibility.** Increase Contrast and Reduce Transparency give the start page a solid background. The start page, shelf and sidebar also go solid in inactive windows.

### Checking the glass

The active fixed sidebar uses regular Liquid Glass and a tint in both appearances. A tint's opacity controls the color added to the material. The system also blurs and blends what is behind the window.

Compare the running window over a patterned background and a plain one. A screenshot of just the window can flatten the material to one color. For a comparison, place a separate opaque window with a synthetic pattern behind the browser. Keep the browser active. Check that nothing overlaps the sidebar and capture only that rectangle from the display. Keep all pictures local.

### Native windows and questions

A standard question has up to 352 points for its content and margins. Website messages get up to 400 points. Only the untrusted message scrolls beyond 104 points at ordinary window sizes. Its source and the response buttons stay in view. Narrow windows can scroll the whole question as a fallback. Use a system button menu for location duration, with no default grant. macOS renders its menu surface.

``Theme`` supplies dimensions, colors and typography. The ordinary window starts at 1320 by 816 points when the system has no saved placement. A 760 by 480 minimum leaves room for a 248-point sidebar and the current question. macOS owns the corner shape. In both sidebar modes, ``SidebarWindowButtons`` centers AppKit’s standard window buttons on the same line as Back, Forward and the sidebar toggle. The buttons target the window they belong to. Drag the space beside them to move the window.

``QuestionHeading`` separates a browser-owned symbol, title and verified host from message text. ``QuestionCard``, ``SaveLogin``, ``ProtectedPlayback``, ``LoginSuggestions``, the tab hover card and the download notice use regular Liquid Glass with the sidebar’s tint, a fine rim and capsule buttons aligned to the leading edge. A site chooses the colors behind them. Without the tint, white text over a white page fell to 2.5:1. With it, text measured at least 7.3:1 over white, black, gray and striped pages in both appearances. Measure those pages again before changing the tint. The verified host is monospaced. Full-screen glass uses the overlay sidebar tint to keep the host readable over moving video. Site information has a single solid area under the permission controls and an exposed native glass rim. Keep labels and messages directly on the card without individual fills. Permission explanations and website messages use medium-weight body text. Short cards fit their contents. A tall card scrolls within the available height, keeping its controls reachable. An inactive window, Reduce Transparency or increased contrast makes the entire card solid. A shielded question opens from a narrow lip into a single rounded surface over 170 ms. The backdrop fades for 100 ms. The buttons stay in their final positions. Refusing works at once, and a button that agrees brightens after `Theme.answerDelay`, half a second, whatever the motion and contrast settings are. Dismissal removes the contents immediately and contracts empty glass for 120 ms. The input shield remains for 180 ms after dismissal. VoiceOver, reduced effects, higher contrast and inactive windows skip the movement. The address field and the sidebar notices for missed history and WebKit updates have solid fills for readable text over any wallpaper. The sidebar uses a solid surface when the window is inactive, Reduce Transparency is on or contrast is increased. Reduced Motion suppresses the animated highlight.

### The app icon

`Plume/Resources/Plume.icon` is the only copy the app uses. Open it with Icon Composer, which comes with Xcode.

- One feather, braided from three strands of glass that meet in the quill: ocean at the back, violet, then ember in front. The strands cross without mixing, like spaces. Every version keeps all three in the same place.
- Each strand has its own group, because glass bends only what lies in the groups behind it. Ocean is solid and the two in front are partly see-through, so their edges carry the reflections. macOS 26 shows the strands through each other without bending them.
- Use at most three groups. Icon Composer allows four, and the label on developer apps needs the last one.
- Leave the bottom right corner empty. The label goes there, clear of the feather’s tip.
- The background uses Icon Composer’s own presets, `system-light` by default and `system-dark` in dark mode, so it matches Apple’s icons. Don’t replace them with fixed colors. Clear and tinted both come from the version Icon Composer calls mono, with its own grays: ember is the brightest and ocean the darkest. Without them the strands run together.
- The file is marked for iPhone, iPad and Mac, because the App Store version uses it too.
- Everything a person can meet carries this exact icon. That includes the Chromium engine and its helpers, which macOS lists in notifications, privacy prompts and Activity Monitor. Those targets share the file and set `ASSETCATALOG_COMPILER_APPICON_NAME` to `Plume`.
- Plume Debug shows the same icon with “Debug” in the bottom right corner, so nobody mistakes it for the Release app. That holds for the direct download and for the App Store version on iPhone, iPad and Mac. Release never carries a label.
- An app only for developers shows its target name there. The Label App Icon build phase runs `AgentTools/label_icon.py` on `Plume.icon`, so a new icon carries over on the next build. Don’t draw or commit a labelled copy. Another app needs the same phase, its generated `<PRODUCTS>/<target>.icon` in its resources and `ASSETCATALOG_COMPILER_APPICON_NAME` set to `$(TARGET_NAME)`.
- After a change, look at all six versions in the drawing styles of macOS 26 and 27, down to 16 points.

### Motion

- **Shelf:** icons rest at 62 points with gaps of 14 and grow to 70 by default under the pointer or keyboard focus. The growth falls off as cosine squared over 176 points.
  The browser follows the local pointer with a short animation on entry and exit. A click selects the icon under the pointer on release. Draw the site image or initial directly over the shared glass plate. The standard plate is 76 points high. Each standard logo fits a 42-point square at rest and up to 56 points on hover. The Settings size and magnification choices adjust targets, plate height and icon paging together. Keep the full target and a separate keyboard focus ring. With Reduce Motion on, icons stay at their configured resting size. The label stays centered on the icon, shortening in the middle at either edge. It clears both the icon and the plate by at least 10 points.

- **Genie:** 520 ms. The top edge travels during the first 62% and the bottom edge during the last 70%, both easing. The sides narrow
  toward the icon. The icon fades into the sheet at the start. Going back plays it in reverse. At any moment it can turn around from where it is.
- **Handoff to a page.** The browser starts the load with the flight. The last sheet fades for 100 ms. If there is no eligible image the sheet uses the pin’s color and icon. Reduce Motion skips the sheet.
- **Dragging a pin:** The held icon keeps its hover size and a small shadow under the pointer. The others make room with a 0.24 s spring. Off the glass the gap closes and a Remove capsule appears above the icon.
- **Cloud:** 500 ms, white in both appearances with a thin gray outline, light from the upper left and a soft shadow. One full cloud grows for the first tenth, parts into four and then into twenty pieces that drift outward and shrink to nothing. The icon is gone before the cloud parts. Reduce Motion fades the pin instead.
- **Sidebar:** A 0.30 s spring for the left edge and an eased slide of the same duration for the sidebar button and Command-S. Only a pointer reveal waits for the edge pause. The page reflows as the fixed column moves. Hover slides over an unchanged page. A dragged edge follows the pointer, then a 0.24 s spring and one trackpad tap mark the change to another size. Names and icons fade out before the other layout fades in, because they stand in different places. An icon grows by 8% under the pointer. Reduce Motion applies the final size immediately.
- **Download:** 640 ms from the pointer to the Downloads button, with a small lift first. Up to five files leave 110 ms apart. The button gives way and springs back within 420 ms, and the notice grows out of it as long. On iPhone and iPad the file flies from the finger to its own button. Reduce Motion skips the flight and fades the notice.
- Motion explains where things come from and go. It can be interrupted, never blocks input, and never runs at rest.

### Reading decisions

The requester and embedding site each have their own line. Long requesting domains wrap inside the question without adding visible hyphens. VoiceOver receives the original host. Tab alert questions also wrap the full authority in the shared heading and use stable-width digits for their budget. Put the safest response first with preferred initial focus. The control for revoking access stays beside the indicators or wraps below them. When New tab needs more room in another language, its visible shortcut yields to the full label. The keyboard shortcut remains active.

### Fingers

The same colors, glass and spacing apply on iPhone and iPad. Text there uses the system’s text styles, so it follows the size the person chose, while the Mac keeps its fixed sizes. ``Theme`` holds both. Quiet words, such as the headers and footers of lists, use the muted ink of ``Theme``, because the system’s secondary gray has only about 3.3:1. Space swatches show the chosen color. For a custom color the editor stores opaque sRGB. The letter on a solid swatch uses black or white. On a system surface, Plume limits the luminance of the ink while keeping the original accent for the glass. For words, symbols and controls they get lighter in dark and a little darker in light, so each has at least 4.5:1. A thing to touch is at least 44 points in both directions and answers up to its edge. See <doc:TouchInterface>.

### Always check

- Light and dark, over a busy, a very bright and a very dark wallpaper. Text keeps a contrast of at least 4.5 to 1.
- Reduce Motion: pages and panels appear without travel. Reduce Transparency: solid backgrounds.
- Every control works from the keyboard, shows its focus and has a VoiceOver name.
- Small window, very large window, full screen, and a long tab title.
- Compare with the picture side by side. "Close enough" is not a result: name the differences.
- Haptics and sounds support an action. They never decorate.

### Tactile feedback

An accepted tab drop gets one system alignment tap. A dragged pin taps when it takes another place on the shelf and when it crosses the point where letting go removes it. A pinch into the grid can tap once when it first reaches halfway. Spreading out can tap as soon as the highlighted card would open on release. Reversing and crossing again within either gesture stays quiet. Keyboard switching, page changes and programmatic layout changes never request feedback. Hardware and system settings decide whether a tap is felt.
