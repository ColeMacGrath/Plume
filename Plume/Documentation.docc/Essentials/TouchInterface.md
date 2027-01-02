# The Touch Interface

How Plume works on iPhone, iPhone Duo and iPad.

## Overview

The Mac's models, storage, sessions, engine and questions are shared. Only the interface is new, in `App/Touch`, because one finger can cross the bar, a strip, the page and a split in a single movement.

```
BarView, PagesView, GridView, TouchShelfView, MacSidebar   draw what Stage says
        │ finger events                 ▲ places and modes
        ▼                               │
Stage                                                      decides what a touch means
        │                               ▲
        ▼                               │
TouchBrowser → TouchSpace → TouchTab                       the shared sessions, for touch
```

- `Stage` is the one owner of the interface state in a window. Its extensions follow the folders: `Bar`, `Grid`, `Pages`, `Shelf` and `Split`.
- `TouchBrowser` joins the shared ``WindowSessions`` of each space with the window. `TouchTab` is the view of one tab.
- `Utilities/Engine/Touch` holds the WebKit parts that only iOS needs.

### What the owner decided

- Three glass buttons: Spaces, the site, Tabs. Holding one, or sliding from it, opens its strip. Letting go on an item chooses it. Going back against the movement cancels.
- The Spaces button draws its mark as one image before the glass moves. This keeps a color emoji together when you switch spaces or return from Settings.
- The strip of the site has Reload, Share, Copy address, New tab, More and Close tab. Only what works now is there, so the start page has just New tab and More. Pin is in More. When the clipboard probably holds a website, Visit copied site joins them in the middle. Seven items stand 48 points apart instead of 56, so the strip keeps its size. In the sidebar style, holding the address shows both.
- Share hands iOS the address, and the page itself for Add to Home Screen when it is secure, loaded and not private. This needs Apple’s permission. See <doc:AppStore>.
- Hold the address, slide to New tab and follow its little arrow farther for New private tab. Slide back to return to New tab. In All tabs, tap the plus for a regular start page in this space, or hold it and slide up to the masks for a private one. Both buttons offer New private tab to VoiceOver. New tab and Close tab keep the longer drag for their second action, so start a split from another item.
- The strip of Tabs shows the last five tabs, then Close tab for the one on screen. With two or more to close, both strips hide Close all tabs behind Close tab: drag it on the way it popped, and drag back to return. A small arrow marks it. Closing all asks first. In the iPad's sidebar it is in the menu of a tab. Open pinned sites close too, but their pins stay, and in private browsing it ends the private session.
- Back and Forward appear beside them only when there is a page to go to.
- A file on its way has its own glass button above Tabs, so the address stays free. In the sidebar style it stands at the lower leading corner of the page. It leaves when the file has ended. Its text grows with the largest text sizes.
- When the system withholds the camera, the microphone or the location, `PageNotice` says so on glass above the address. **Open Settings** opens Plume's page in the Settings app. The same glass names an open HTTP connection that the person allowed. It stands above every call, makes room for a file on its way, and waits behind strips, cards, questions and the keyboard. ``BrowsingNotice`` gives it the words and the timing of the Mac. It stays until someone closes it while VoiceOver or Switch Control is on.
- In the sidebar style, the address says Not secure in front of an HTTP host, or shows the warning symbol when the host needs the room. At text sizes above Large, the warning has its own line above the host. On the main button the open lock has the same words for VoiceOver.
- The bar shrinks to the address while the page scrolls down. When another tab comes to the screen, the bar returns before the tab changes. SwiftUI draws pending changes before an animation starts, so the other order can leave a button at its folded place.
- A new page opens in a circle that grows from the touch.
- Swiping the site button changes tabs, and past the last one opens a new tab. Dragging it up shows all tabs.
- In All tabs, swipe sideways across a tab to close it. Slide back before lifting to cancel. Hold a card first and drag it onto another to open both in split view. On a shared card, each half has its own swipe and close button. Hold the shared card to separate the pages.
- Pulling the page down reloads it. Pulling down to the left closes the tab, to the right opens a new one.
- A private tab shows a mask and its position on its card, never its page, title or icon. The mask fades in while the page shrinks.
- Without a device passcode the private lock can’t check anyone. It says so and waits for a tap on Show.
- A tap on a pinned site opens it. Holding it edits or moves it.
- The time, the date and the pinned sites stand in the middle of the start page, well clear of the bar. See <doc:StartPageFlow>.
- Pinned sites that don’t all fit on the start page stand on pages with dots below the glass. A quick push sideways or a tap on the dots turns the page. A slower slide still chooses the site under the finger. A site that is being moved turns the page when it rests at the side. While all sites fit, nothing changes.
- In Spaces, a tap opens a space and the pencil beside it edits it. A new name or color reaches every open window at once.
- A site found by typing always shows its host, even if the page’s title repeats it. Only the field keeps its size beside the keyboard. The results grow with the largest text sizes. With the accessibility text sizes, the choices in Layout stand below each other, so their names stay whole.
- Private browsing is the last item in Spaces, always dark, with its own temporary data. A shortcut opens a blank page without replacing earlier private pages. Returning to a locked session still requires authentication. See <doc:SettingsFlow> for hardened browsing.
- iPad offers this style and one with the Mac's own sidebar and start page. The sidebar needs a window at least 744 points wide.
- Two pages stand one above the other in windows under 560 points, and in upright ones under 700. That covers an upright iPhone, an open iPhone Duo held upright and an upright iPad with its sidebar. Otherwise they stand side by side. A partly folded iPhone Duo always divides them at its fold.
- A tab from the strip, a tab from the sidebar or a pinned site can be dragged onto the page. Guides show both halves as this window would divide them. So can the page itself: hold its address and carry it past the strip. A closed site opens there, and a half without a site shows the start page until one is chosen. Choosing a pinned site that already stands in the split opens it a second time as an ordinary tab. On the shelf of the touch style, a split begins at the outer fifth of the page, because letting go in the middle removes the site. On the shelf of the Mac style, a site can only move or go away, as on the Mac.
- More has Split view for one hand. Holding the separator offers to hide the gap or leave split view. Leaving keeps the page in use, and an empty half goes away. A partly folded iPhone Duo keeps its gap, because nothing should stand on the fold. VoiceOver reads the share a page really has, and offers to change it only where the separator can move.
- Opening a site from a standalone start page uses that tab. A shelf pin opens its own tab and removes the empty one. Back shows the shelf again after the pin’s page history runs out. A waiting half of a split keeps its place.
- In the sidebar style, an open start page has a row like any other tab, as on the Mac. The house button shows it, and New tab opens it ready for an address.
- In the sidebar style, swiping sideways with two fingers on a trackpad or one on the screen over an empty part of the list shows the next space. One swipe moves one space. Up and down still scrolls the list.
- Tap the space name to choose or manage spaces. On iPad, SwiftUI chooses which side of the button has room for the popover.
- In the sidebar style, a pointer that rests on a tab shows the same card as on the Mac, with its page, site and close button. Without a pointer, the chosen row shows its close button and every row has a menu.
- In the sidebar style, holding and moving carries a tab or a pinned site to another place in the list, onto another tab to share the page, or over the page to one half of it. A quick pull sideways goes to the page at once. The address can be pulled over the page too.
- In the sidebar style, Settings has the size and magnification of the shelf, as on the Mac.
- The address and tab rows grow with accessibility text sizes. The controls above the address stop at the largest ordinary size, like those of the bar.
- Nothing of a page stands behind Plume’s controls at the top. In an iPad window, or with the sidebar hidden, pages start below the window buttons and the sidebar button.
- On an iPhone Duo the address stays at the bottom with the whole name. Open, it can stand at either side.

`Feel` holds every distance, time and spring of these movements.

### Glass without flashes

The bar uses one `GlassEffectContainer`. SwiftUI animates the glass directly. Rebuilding each piece for every step of a tint change made More feel uneven on iPad Air.

- More grows out of the address button. It has no separate flying icon. The strip stays joined to the button until it closes. Its panel and key shrink into the card with the same tint as the card.
- The address hides when More opens. Only the label waits to fade back in, so the glass can move immediately.
- A space flies home with its own letter or emoji and color. It shrinks away as it reaches the Spaces button. Reduce Motion skips the flight.
- A strip closes once. Only the closing strip can be removed when the animation ends. Its items stop answering touches and leave the accessibility tree as soon as it starts closing.

After a change here, film the screen and look at single frames, in both appearances. A flash lasts one or two of them.

### Touches and the page

The page always gets its touch first. Plume follows along with simultaneous gestures and takes nothing from a website.

- Never put a view over the page to catch a gesture, not even a clear and narrow one. A website can have a button there. `EdgeSwipe` uses the system's own edge recognizer for this reason.
- The system can take a touch away. Every movement therefore has an ending for a cancelled touch.
- Change tabs before an animation, never inside it. Otherwise a circle opens over the wrong page.
- Read what covers a view before any early return, so SwiftUI watches it.

### Dragging tabs

All tabs and the sidebar use the system’s drag, so holding opens the menu and moving on lifts the tab. `CarriedCard` names only the tab, for this app alone, and never a site or address. A page would take a drop for itself, so `LiftTarget` covers the window while a tab is lifted from the sidebar and at no other time.

### What both platforms share

The sidebar on iPad is the Mac’s: ``TabsView`` with its list, pin tiles, menus, space chooser and hover card. Only its frame is separate. `MacSidebar` adds the sidebar button, Back, Forward and the address, and the Mac has its window buttons there.

``TabHost`` is the seam between them. The list asks it to open, close, pair, pin or carry a row. ``TabsModel`` answers on the Mac, where a tab changes in place. `Stage` answers on iPad, where a page opens in a circle beside its row and a carry follows a finger. ``Theme`` gives a finger taller rows than a pointer. The Mac's drag and its event monitor stay out of the iPhone and iPad app, and the finger's parts stay out of the Mac app.

``StartPageView`` with ``PinShelf`` is shared the same way. The touch style keeps its own shelf, because sliding over it is a gesture of its own. Both draw ``PinPicture``, so a closed pinned site is gray and an open one has its colors everywhere. Texts such as the state of a download and the target of a link rule come from their models. Rows stay separate where the devices differ: a finger needs 44 points, swipes and a share sheet, and the Mac opens Finder.

### Questions

A question grows out of the site button and stays until it has an answer. It uses the same views as the Mac, with the same half second before anyone can agree. Websites can also ask for motion and orientation on these devices. ``SitePanelModel`` keeps one such request waiting while another question is open, because maps ask for motion and location at once.

**File permissions** keeps the file’s card open and uses the same glass, buttons and delay as a website question. The file leaves the reading order and stops receiving input until the card has closed. Choosing a folder opens the system picker, then returns to the card to ask about access. See <doc:SitePanelFlow#Local-HTML-files>.

In either iPad layout a long question scrolls within the available height. File, website and device questions and Library confirmations stack their buttons when a row would cut off the labels. System alerts, menus, file pickers and share sheets retain their platform controls.

### Home Screen quick actions

Hold the app icon to open a new private tab, start an ordinary tab, show bookmarks or show downloads. The last three use the window’s ordinary space. The menu has fixed titles and system symbols in every session. It never names a page or transfer.

SwiftUI manages the scene. A small UIKit delegate receives only the selected item type from iOS at launch or on return. Only the receiving window consumes it, after restoration and activation. Unknown actions never open anything. The private lock still covers an existing session.

### Leaving the app

`TouchLaunch` saves every open space when the app goes to the background. iOS can end pages at any time, and Plume loads one again when it is shown. Text in a form that wasn't sent is lost then. Audio and calls continue in the background. <doc:BrowserFlow> describes a page that stops in front of the person.

A page that ends the whole app would do so again at every launch, because Plume opens the last page by itself. `RestoreWatch` counts launches that end before Plume ran for ten seconds. Leaving the app also ends the count, so quitting early or switching away is never taken for a problem. After two in a row `RestoreQuestion` asks before anything loads: Start with a new tab, or Review saved tabs. Until the answer, every window and space shows its start page, and all tabs stay in the list. One number in the preferences is all that is stored. Private tabs never come back, and the Mac doesn't need the question because its windows always open on the start page.

If the encrypted storage can't be opened or written, `StorageNotice` says so. Plume never starts over with an empty one.

### Links from other apps

Several links can arrive together. Plume shows the last one. The others become sleeping tabs that load once they are opened, so their addresses are saved and cost no web process.

### Several windows on iPad

Open another one with Window → New Window in the menu bar, or hold Plume in the Dock. Every window shows the pins of its space, and a change in one appears in the others. A closed window keeps its other tabs for the next one that opens. See <doc:TabsFlow#Several-windows>.

### The iPad menu bar

Use the menu bar in either layout. File opens tabs and Downloads. Shift-Command-N opens a private tab in this window. Command-T opens a start page ready for typing. Command-L edits the current address. Command-W closes a tab. On the last empty start page it closes the window. Shift-Command-W closes the whole window. Option-Command-K closes a tab and keeps the window open. Shift-Command-T reopens a closed ordinary tab.

Page has navigation, Find on page and site settings. Command-F uses the system’s Find controls in the focused document. More waits for the card to close before showing Find. For three seconds after the search opens, only a new touch gives the page the keyboard. WebKit answers a tap late, and SwiftUI returns the keyboard when the More card closes. Either one would close the search at once. A new touch in the page closes Find, even on plain text. Moving the pointer or using Find’s own buttons keeps it open. View has zoom, Layout and the sidebar toggle. In a wide window, choose the sidebar in Layout and use Control-Command-9 to focus its list. Use the arrow keys to select a tab and Escape to leave the list. In the touch layout, Shift-Command-Backslash opens or closes All tabs.

Tabs → Switch to tab lists open pages in this window. Use Command-1 through Command-8 for the first eight and Command-9 for the last. Control-Tab and Control-Shift-Tab move forward and back. Control-Command-2 starts or leaves a split and Control-Command-1 switches sides. Spaces cycles through ordinary spaces. Library opens history, bookmarks, link rules and the archive in ordinary browsing.

The menus follow the active window. A locked private session publishes no tab titles or actions. Sheets and questions take precedence over browser shortcuts. See <doc:SettingsFlow#Shortcuts> for the shortcuts you can change.

### Moving to a new device

The storage key never leaves its device, so the sealed files are kept out of the device’s backup. A new iPhone would receive files that nobody can open. Plume starts empty there. With <doc:SyncFlow> on, the synchronized items return. Saved downloads are ordinary files and stay in the backup.

### Pictures

Website icons and pictures are decoded in `PlumeImageHelper`, a separate extension with Enhanced Security. The Mac uses its XPC service for the same job. See <doc:Security#Image-and-file-boundaries>. The simulator can't run an extension with this protection, so its builds leave the protection out.

### Checking

Use an iPhone, a closed and an open iPhone Duo, and an iPad in both styles and several window sizes. Debug builds open a page or a screen directly with `-uitest-open <address>` and `-uitest-sheet <name>`. After the simulator was idle for hours, its first touches arrive late. Start the app again before judging a movement.
