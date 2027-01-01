# Settings

Manage Plume in one native Mac Settings window.

## Overview

Press Command-Comma to return to the last pane. Release remembers only the pane name for navigation. Debug keeps the selection in memory.

- **General** has the default browser, optional <doc:SyncFlow>, suggestions, search providers and shortcuts, Start Page shelf sizing and magnification (also on iPad in the Mac style), when to archive sleeping tabs, download location and optional PDF opening and, last, links to Plume’s privacy policy and support page. Suggestions and changing the default browser are available in Release. VoiceOver presents the search engine choices as radio buttons that share the selection shown in the pop-up menu. The archive interval applies to all ordinary spaces. Shelf choices apply to all windows and Release remembers them locally. Extra tracking protection is an optional ordinary HTTPS default for new navigations. Private windows retain their existing default and per-site choices continue to apply.
- **Spaces** manages names, colors, ordering and removal. Removing a space also deletes its saved logins and passkeys, and the question says so. Use the sidebar to switch the active space. See <doc:SpacesFlow>.
- **Extensions** reviews access in the named ordinary space. Window → Extensions and the puzzle piece open this pane. A provider’s own options still open in an isolated, full-size tab. See <doc:ExtensionsFlow>.
- **Links** shares its rules with Library → Link rules. See <doc:LinkRulesFlow>.
- **Privacy** manages proxy servers, per-space routing modes, global and space kill-switch rules, and the manual panic kill switch via ``ProxyPreferences``, alongside HTTP exceptions, autoplay grants, and location lookup. Window → Proxy & Kill Switch and Window → Location Access open this pane. Test shows TCP latency to the proxy. A listening port can still reject a CONNECT tunnel or credentials. The active blocked tab checks again after short delays of 1, 3, 10 and 30 seconds. Returning to the tab or testing the proxy in Settings can restart recovery later. A site’s lock keeps per-page controls attached to the verified document. See <doc:SitePanelFlow>.
- **Shortcuts** changes the keyboard commands listed below.

Under **Privacy → HTTP exceptions**, enter a device on your own network with an optional port and choose **Add HTTP Exception…**. Confirm the exact destination and space. The list stays on this Mac. Remove an entry to ask again. A private IP may identify a different device on another network. See <doc:Security>.

### Hardened browsing

On Mac from macOS 26.4, open Settings → Privacy → Browser. On iPhone and iPad, open Settings and scroll to Hardened browsing below Privacy. **All websites** covers every WebKit space and private session. Turning it off restores the separate choices below it. **In** followed by the space’s name covers that ordinary space across windows. Switch spaces to change another one. **Private browsing** covers each private session and starts on. The other two switches start off.

These defaults stay on this device. Reload open pages for changes to take effect. A temporary site choice wins over the default. See <doc:SitePanelFlow> for its lifetime and the cost of isolation.

### Local assistants

In **General**, **Allow MCP assistants** starts off. ``AssistantSettings`` enables local launches without starting a listener. **Set Up…** shows ``AssistantSetup`` for this build. Copying places a path that may include your user name on the pasteboard. Plume never edits another app’s configuration. Merge entries with existing servers and restart your client.

Codex uses one configuration for its app and CLI. Choose either method. Claude Desktop Chat uses its Desktop JSON. Claude Code uses the same user registration for its CLI and local Code tab. The local Code tab also reads Chat’s entry. The standalone CLI can import it once using `claude mcp add-from-claude-desktop`. Other clients can use the single JSON server entry.

Match each connected row to the Plume process ID in the temporary window. Treat client names as unverified. Turning access off ends all sessions for this build. Reconnect after enabling again. Automatic browsing is an explicit one-session decision inside the temporary window. Website JavaScript requires its own choice in the temporary window, either for one WebKit site or for the session. Ordinary changes still require individual approval. Saving a proxy ends Release sessions. See <doc:BrowserFlow> and <doc:Security>.

### Adding preferences

Put every new browser preference in this window. Start with the most closely related pane and keep the native toolbar stable. Use the shared theme, platform controls and a visible space label for scoped changes. Route other flows through the app and use the same model or preference key for every entrance. Show the same value in a contextual control. Open a space’s sensitive controls only when selected. Exercise direct menu routes, reopening, keyboard navigation and both appearances. Check that switching spaces clears drafts and stale permission decisions. Private tabs save no site choices, so Site permissions names the ordinary space underneath and repeats that name in its confirmation.

### Privacy policy and support

``WebsiteLinks`` ends General on the Mac and Settings on iPhone and iPad, where it follows the version number. App Review [guideline 5.1.1](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage) asks for a privacy policy that is easy to find in the app. The direct Mac version shares the same links.

``WebsitePage`` is the only place with the addresses. They lead to the Spanish pages when Plume appears in Spanish and to the English ones otherwise. They are fixed HTTPS addresses without a query, so opening one tells the website nothing about the person or the app beyond an ordinary visit. Nothing is contacted before the click.

A link opens in a new tab of the last ordinary window. On iPhone and iPad it closes Settings and uses the tab on screen if that one is empty. In private browsing the page opens there too. When no window can take a tab, such as with only a private window on the Mac or in a full space, the system opens the link in the default browser.

### Shortcuts

On iPad, open Plume → Browser Settings… in the menu bar and scroll to Keyboard shortcuts. The system Settings item opens iPadOS Settings. Site permissions and Library → Link rules open the corresponding pages in the same Plume settings sheet. See <doc:TouchInterface#The-iPad-menu-bar>.

On Mac and iPad, choose between two assignments each for History, Bookmarks, Focus tabs, Show or hide sidebar, Pin tab and Close tab. Restore Standard Shortcuts resets just those six. Changes apply to all windows. ``SettingsModel`` reads only recognized action identifiers from preferences. Debug keeps the choices in memory.

The archive interval uses a compact picker with radio choices for assistive activation here and in Library. The two controls share one preference. Shortcut buttons expose the selected binding and present the same native menu for keyboard, pointer and assistive activation.

### Keys and focus on Mac

Command-S toggles the sidebar. To use Control-Command-S instead, choose it under Show or hide sidebar. It returns to the last visible size, full or icons only. View → Show Icons Only changes between those two. Shift-Command-S always means Save Full Page as PDF in an eligible window.

Tabs → Switch to tab uses Command-1 through Command-8 for the first eight open tabs and Command-9 for the last. Control-Command-9 focuses the list by default. Choose Option-Command-9 in Shortcuts for the alternate binding.

File includes a customizable Close tab command alongside Close. Command-W closes the selected page. Use it again on the last empty start page to close the window. Shift-Command-W closes a browser window with all its tabs. Auxiliary windows retain Command-W. Use Page for navigation and Show Start Page (Control-Command-H), and Tabs for pinning and sleep. View controls zoom and the sidebar. ``SidebarCommands`` reads the focused browser even when the sidebar is hidden. A modal decision disables competing actions. ``BrowserKeys`` keeps the shortcuts for tabs, windows, the address, Back, Forward, Reload, site information, the sidebar, the PDF, Settings, hiding, minimizing and quitting for the main menu. Command-Period belongs to Stop only while a page loads. Websites get other shortcuts first, such as Command-D, Command-F, zoom and Print, and Plume uses them if the page doesn’t.

### Five taps on the feather

Five clicks on the feather in General open the feather game. On iPhone and iPad the taps go on Version at the end of Settings. ``SecretTaps`` counts them for both. It isn’t a preference, so nothing is stored. See <doc:GameFlow>.

### Undo

Use Shift-Command-T for Undo Close Tab. Edit also offers Redo Close Tab. The selected destination must still match the restored one and the address draft must be empty. Command-Z stays available for text editing. See <doc:TabsFlow>.

### Default browser

Release registers as a viewer for HTML and handles HTTP and HTTPS. Make Default in Settings asks only for the URL schemes. It leaves file associations to macOS. Plume checks the app currently assigned to HTTPS and HTTP and asks macOS only for missing assignments. Cancellation stops further requests. If one scheme still points elsewhere, review System Settings. Debug on the Mac has no registered web schemes, file types or sign-in service in either version. See <doc:BrowserFlow> for iPhone and iPad.

iOS lists a browser in its settings only when the app carries Apple’s default browser entitlement. Until it is granted, the iPhone and iPad version leaves this row out instead of offering something that can’t work. The `PLUME_DEFAULT_BROWSER` switch brings it back. See <doc:AppStore>.

### Local HTML

Each HTML or HTM file opens as an isolated document. Use File permissions in the sidebar to allow JavaScript, internet access or related files separately. The project picker accepts a folder containing this file. Allow Once is temporary. Remember File applies to one document. Remember Project also covers future HTML files and subfolders. Granting both internet and folder access can expose private files. Review or revoke a remembered grant in Privacy. Private windows cannot remember it. Command-R reloads the file and Command-W closes its tab. The viewer accepts regular files up to 32 MiB. Downloads, device requests, uploads and automatic top-level web navigation stay unavailable. A direct HTTPS link needs internet permission and a script-free page. It opens as an ordinary tab.

The App Store version allows JavaScript the same way, in Lockdown Mode for that one document. WebGL, WebAssembly and calls stay off there, and File permissions says so. <doc:Security> has the reason. On iPhone and iPad, tap the file symbol in the address, or More → Site, to find File permissions and the folder picker. They allow a file once only, because there is no list there to take a remembered choice back.

### Autoplay

Use the address lock to allow playback on a trusted site. Settings → Privacy lists the current space’s autoplay exceptions. Remove a site there to require user action again on future loads and already open WebKit documents where the live policy update is available. A playing video may continue. If the page needs a reload, save your edits first.

### Chromium security list

Settings → Privacy → Browser → Keep the list up to date is on by default and applies to every space. Plume then asks Google for Chromium’s list of refused certificates at most every six hours, while you use Chromium. After a failed check it tries again in ten minutes. The card says when Plume last checked, or that it is waiting because the proxy rules or the kill switch leave no route that every space allows. See <doc:Security> for what is contacted and its limits.

### Secure DNS

Settings → Privacy → Browser → Use secure DNS in Chromium starts off and applies to every space. ``SecureDNSSettings`` explains it and turns it off while proxy rules or the kill switch are on. ``SecureDNS`` tells a running engine at once. See <doc:Security>.

### Work sign-in

Settings → Privacy → Sites lists the servers that may use the Mac’s work account or a certificate in this space. Remove one to be asked again.

### Browser engine

Settings → Privacy → Browser engine chooses the default for new pages in this space. Site rules below it list the exceptions. Type a site such as `example.com`, or paste its address, choose an engine and press Return or Add Rule. A rule covers the site and its subdomains, and the most specific rule wins, so `docs.example.com` can stay in WebKit while the rest of `example.com` opens in Chromium. A rule with a port other than 443, or for an IP address, covers only that exact authority. Change a rule’s engine in its row or remove it. A typed rule can’t name a suffix that unrelated sites share, such as `co.uk` or `github.io`. Page → Engine for This Site can, because `github.io` is also a site, but that rule never covers the names below it. Each space keeps up to 256 rules. Rules apply to newly opened pages and typed addresses. Links followed inside a page stay in its engine.

Page → Engine for This Site sets or clears the current site’s own rule and reopens the page when its engine changes. When a parent domain has a rule, the clearing option is named after that domain instead of Same as Space. Rules from earlier versions were stored only as digests. They keep working and appear in the list the next time their site opens. Remove Earlier Rules discards the ones that haven’t appeared yet.

### Per-space and shared choices

Under Privacy → Proxy expand Services while using a proxy. Set defaults for calls, downloads and suggestions, then override or inherit each choice in the current space. A verified route remains necessary even after choosing to allow a feature. Device and website consent stay separate.

A space that sends all traffic through a proxy still connects directly to this Mac. Turn on Allow local network names to reach names such as `nas` or `printer.local` directly too. It’s off by default, because another device can answer to such a name on a network you don’t trust.

``ProxyReloadQuestion`` appears when a change would reload open pages. It names how many, and Cancel keeps the old rules. Settings asks the same in a dialog. The kill switch never asks and never waits for another change. It reads Closing connections until both engines have stopped, and says so if it couldn’t be saved for the next launch.

Updates and security notices share an app-wide selection of automatic routing, a saved endpoint or pause while protected. Conflicts stop the check, and so does a path rule that could apply to the download. The iCloud choice requires explicit confirmation and does not enable sync. The kill switch overrides both services.

The Sites section lists HTTP exceptions, location access, local document grants, autoplay choices and the sites that save files without asking. Window → Location Access opens Sites. Proxy shortcuts open the Proxy section directly. Select **Browser** in Privacy to manage Safe Browsing, cookies and local storage. Google Safe Browsing applies to both window types. Paste an individual API key into the secure field and choose Use Key. A stored key does not confirm a successful check. Replace or forget the key here. Debug forgets it on quit. In Proxy & Kill Switch, pause Google checks under protection or use a compatible route, globally or per space. See <doc:Security>. Temporary storage and cookie choices apply to newly opened Chromium pages. Confirm a saved profile reset only after checking the named space.
