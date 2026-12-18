# Changelog

What changed for the person using Plume, newest first.

## Unreleased

- Slide the sidebar and page together with the sidebar button or Control-Command-S. Pause briefly at the left edge to reveal it without resizing the page. Window buttons stay aligned with navigation after switching windows. The live page reflows as the column moves.
- When the sidebar is hidden, see the committed site after a change and during a request. Permission and website questions open near the upper left, with the site on a solid background and the choices together on the left.

- Drag tabs above the sidebar divider to pin them, or reorder them within the window. Closing a pin keeps its destination. Command-9 focuses the list for arrow-key navigation.
- The sidebar shows the committed site and a summary of downloads. History and update notices have a solid background to keep them readable. Site icons use embedded images or local symbols without extra requests.

- The page reaches the window edges beside a glass sidebar. Website messages and permission requests show the requesting site on a solid card.
- Plume now offers English and Spanish, including the permission descriptions shown by macOS.

- Plume checks for drafts inside web components before following a link or using Instant Back. On macOS 26, some closed components can still escape detection.

- Ordinary Release windows now save local history without URL queries or fragments. Plume encrypts history, search text, bookmarks, saved tab addresses and new backups. Keep the original Mac Keychain item to restore them.

- A page that finishes loading while Plume saves history at quit no longer causes its window to disappear on relaunch.

- Use a website’s full-screen control after interacting with the page. Plume keeps the top site and an Exit button visible. Escape also returns to the page.

- Shelf icons now grow from 62 to 70 points by default. Lab’s Largest icon slider still goes up to 140 points. Clicking exactly halfway between icons now picks the icon on the right consistently.

- Share files with an HTTPS page using the Mac file picker. Check the site in the sheet before choosing Share. Plume requests read-only access to the files you select.

- On macOS 27, allow location for a single page, for 24 hours or until reset. Use Window → Location Access to remove a saved grant without visiting the site. Revoking access or reaching the time limit closes affected pages.

- Ordinary websites can run JavaScript. Change the choice per site and space, then reload when ready. Scripted pages stay awake to protect drafts.

- Export ordinary local data while Plume is closed and restore it into an empty installation. Existing tabs migrate in place.

- Enlarge a playing video from the address bar and press Escape to return. The site name stays visible.

- Plume explains connection problems, certificate failures and page crashes. It offers safe recovery actions and a reminder to reopen after a detected WebKit update.

- Clicked downloads save inside Plume. Completed PDFs with a PDF header and confirmed quarantine open in Preview. The downloads window is still to come.

- Review a new window request and open its destination in a related tab. Plume warns before leaving pages with possible unsent form edits.

- Plume requires a Mac with Apple silicon.

- Camera and microphone questions name the requesting site. Reset site permissions clears answers for that site.

- Ordinary Release tabs share site data in the same space. Sites can keep you signed in after quitting.

- Create tabs with Command-T and choose one with Command-9. Pin a tab to keep its destination after closing it.
- Unused pages can sleep after five minutes. Choose Keep awake to keep a page live. Release remembers ordinary tabs when you quit.

- Press Command-L to open an HTTPS address or search Google. The current site stays visible while another page loads.
- Go back and forward with the keyboard or a two-finger swipe. Reload or stop from the address controls.

- Each new tab opens a short article that works offline in light and dark.

## 0.1

- Plume has its own icon, in six versions: default, dark, and clear or tinted in light and dark.
- Plume opens an empty window.
