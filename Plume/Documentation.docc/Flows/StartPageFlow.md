# Start Page

A new tab shows the time, the date, a search field and your pinned sites.

## Overview

On iPhone and iPad, opening an address uses the empty start tab. Tapping a pin opens its tab and removes the empty start tab. Back can show the shelf again. See <doc:TouchInterface> for split pages.

### The clock

``StartClock`` shows the hour in large, thin figures and the day below them, both in the format of the person's region. It draws again only when the minute changes, and only while a start page is on screen. The new figure rolls in, or appears at once with Reduce Motion. The figures leave out morning and afternoon, and VoiceOver says it. ``StartName`` adds the name of the space below the date while no sidebar shows it, and a private window always says so.

### On iPad in the Mac style

``StartPageView`` is one view for the Mac and for an iPad with the Mac's sidebar. Both have the same clock, shelf, magnification, reordering, removal cloud and arrow keys. Three parts differ. The iPad draws the color of the space behind the page, because an app there can't see the wallpaper. Its search field opens the search card, and typing on the page does the same without losing a letter. The keyboard starts on the shelf. The first arrow key only shows where it stands, so nothing is marked for someone who uses a finger.

### In the touch style

The clock and the pinned sites stand together in the middle of every iPhone, iPhone Duo and iPad window, at least 40 points above the bar. A thumb on its way to the address then never lands on a site. `StartPlaces` measures it. Windows less than 500 points high show one line of smaller sites and dots for the rest. A closed iPhone Duo gives the shelf the same edges as its address. A partly folded one keeps the clock in one half and the sites in the other.

### On Mac

Press Control-Command-H, choose Page → Show Start Page, or click the sidebar’s house button to reveal the shelf while keeping open pages. Plume reuses an empty start tab when one exists and otherwise creates one. Press Command-T, then Return in the empty command bar for a separate fresh tab. The search field takes keyboard focus as soon as the start page appears, including after closing the last page or dismissing the command bar. Type an address or search, then press Return. Command-L or the sidebar's search button focuses the same field. Typing directly on the Start Page stays local. Click the field to move it into the <doc:CommandBarFlow> and see matching tabs, bookmarks and visits. The click carries over your draft without sending it to a provider. Further edits follow your suggestion settings. Escape closes the command bar and restores your original draft. Escape clears the draft. An invalid address stays in the field for correction.

The native search field has its own AppKit field editor. The named text field exposes the editable value. Its temporary editor does not appear as a second input in the window's accessibility hierarchy. The field editor owns text and selection while editing. Result updates leave the active editor alone. Marked text stays with the input method until composition ends.

### Window background

``StartBackdrop`` blurs the desktop and other windows strongly and keeps their colors. macOS draws it with the material of its own full-screen interfaces, outside Plume's process, so Plume never sees the wallpaper. Only a 10% tint lies over it. ``StartShade`` adds a soft shade behind the words and fades out before the edges, so the rest stays clear and the text stays readable over bright and dark pictures. The search field keeps a solid fill. The pins sit on a single Liquid Glass shelf. Inactive windows, Reduce Transparency and Increase Contrast use a solid background.

### Open a pin

Click a site icon or press Down from the search field. Left and Right move through the shelf, including pins on another page. Return or Space opens the selection. Up or Escape returns to search. A dot marks an open tab, including one asleep. Opening a closed pin reuses its tab. Command-1 through Command-8 switch open tabs in sidebar order. Command-9 selects the last one. These shortcuts never open a closed pin.

The shelf rounds the corners of site images as it draws them. On Mac, the icon keeps those same rounded corners throughout the opening and return animations. The sidebar, page snapshots, saved pictures and iCloud copies stay unchanged.

The shelf centers each icon vertically on one shared glass plate, including as it grows. By default hover grows the image from 42 to 56 points within the original 62 to 70 point target. Settings → General → Start Page provides small, standard and large resting sizes, and offers off, standard or strong magnification. The plate accommodates the selected peak and the shelf pages its icons to fit the available width. Reduce Motion keeps them at rest. Names stay centered over their icons, including at either end of the shelf. Open dots stay at the same height. The outward and return animations use that same center. It follows the pinned order, which is the same in every window of the space. An empty shelf skips shader preparation. A new tab starts keyboard selection on the first pin. Only the original start page follows a returning pin. It fits up to eight icons at once, with arrows for the rest. Only pins with a committed site appear. Pin a site from the sidebar with Option-Command-P. A new window without pins shows a hint.

### Move, edit or remove a pin

Drag a pin along the shelf to give it another place. The others make room, and the sidebar follows the same order. Drag it off the glass and a Remove label appears with one alignment tap. Let go there to take it off the shelf, as in the Dock. ``ShelfLift`` asks for a clear pull before it offers removal and a smaller one to take it back, so an unsteady hand never switches between both. A held pin cannot leave the page. When macOS cancels the drag, the pin returns to its place.

Removing works like Unpin tab. A closed pin goes away. A pin with an open page becomes an ordinary tab, so no page is lost. Pin the site again to bring it back.

``PuffView`` replaces the removed pin with a small cloud that breaks up in half a second. ``Puff`` places its pieces for each frame and a Metal shader draws them. The shader compiles when the pointer enters the shelf, and nothing keeps running after the last frame. ``ShelfExit`` holds the cloud apart from the shelf, so it finishes even when the last pin leaves. With Reduce Motion the pin fades and there is no cloud.

Right-click a pin for Edit Pin and Unpin tab. Edit Pin changes the name, icon and address, as in <doc:TabsFlow>. Private windows only offer Unpin tab. VoiceOver and other assistive apps can move a pin earlier or later without dragging.

### Moving between a pin and the page

The pin starts loading when selected. The first pin after launch animates even when there is no selected start tab. Back or a reversal creates that tab only when returning to the shelf. Click the moving sheet or press Escape to reverse it. Once the site is open, Back visits earlier web history first. At the first page, Back returns to the original shelf. The pin remains open. Sidebar selections skip the animation. Reduce Motion switches instantly.

``GenieSheet`` runs a single layer effect over a temporary image. The default sheet uses a representative color sampled once from the visible pixels of the existing, bounded pin thumbnail. Transparent or missing art falls back to the stable local pin color. The thumbnail or initial appears in the sheet. A waking page can supply its existing picture. On return the app allows the engine up to a quarter of a second for an eligible picture, then proceeds without one. The picture never handles input.

### Privacy and cost

``StartSearch`` keeps a local draft. The window validates a submitted draft with ``AddressInput`` and opens a browser page only after submission or site selection. An explicit visit becomes eligible for ordinary history. A restored address follows the existing restoration rules in <doc:TabsFlow>.

``ShelfPin`` carries a tab identity, a single line of up to 64 Unicode scalars, a bounded authority, a small raster and the open state. The shelf never loads an icon from the network. An ordinary Release pin can show a locally saved thumbnail even before its page opens. It shares the sidebar’s decoded image and page-name initial during the flight. When the title is missing or an address, the shelf derives a short name locally for simple sites, dropping www and the suffix. It keeps more detail for ambiguous hosts, addresses with ports and numeric hosts. VoiceOver can still read the authority. The shelf and sidebar share any custom label and image set in Edit Pin. New ordinary pins keep their original short names in the encrypted local tab record. A later page cannot rename the pin. Private pins keep names and images only in memory. Captions and icons are untrusted. Activation uses only the tab identity.

See <doc:Look> for the window treatment and <doc:Performance> for the launch measurement procedure.

### Temporary pins

The private shelf identifies its window and warns that pins end with it. It does not import ordinary pins. See <doc:SpacesFlow>.

### Search and pin images

Start Page uses the same provider and one-search shortcuts as the <doc:CommandBarFlow>. Typing here before opening the command bar stays local. Only submission creates a search request. Automatic website icons stay within 112 pixels per side. Large icons with Strong magnification reach 88 points on Mac, or 176 pixels at 2×. For custom pins, Plume can keep a losslessly compressed 192 × 192 copy. If it needs too much space, Plume uses 112 × 112 instead. A small original can still look soft. To refresh an older custom pin, choose the original picture again in Edit Pin. With <doc:SyncFlow> on, other devices receive the display copy when space allows. The smaller thumbnail stays usable while the helper prepares the picture or if the helper is unavailable.
