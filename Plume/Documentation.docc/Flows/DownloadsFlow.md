# Downloads

Save linked and generated files. Open a verified downloaded PDF from Downloads or opt into automatic opening in ordinary windows.

## Overview

The window registry owns one ``DownloadsModel`` for the initial ordinary space. The sidebar button appears when the list has entries, including previous receipts, paused attempts and failures. The sidebar button opens a native popover with the five newest downloads, transfer controls and a Show all downloads button beside the title. That button opens the full ordinary window or the current private window’s sheet. The popover fits up to two rows as their contents change. Scroll to reach older entries while the title and overall progress stay visible. Opening either list loads saved receipts before showing them. Window → Downloads opens the ordinary list even when empty. Opening the popover moves keyboard input away from the page, including either side of a split. Press Escape to dismiss the popover or the full window. A ring and the popover’s progress indicator show average progress for running transfers, counting unknown lengths as zero. See When a download starts for what a new file shows. Completed files go to the Downloads folder unless you choose another place, as described in Choosing a folder below.

On Mac, pause at the left edge to reveal a hidden sidebar, then click Downloads. The sidebar stays open as you move the pointer into the list. Dismiss the list with Escape or click outside it. If the pointer is back over the sidebar, it stays visible until you move away.

Done or Escape closes the full list, including when there are no downloads to clear. Closing the list leaves its transfers running.

### When a download starts

A new file shows where it goes. On Mac it flies from the pointer to the Downloads button in ``DownloadFlight``, the button gives way for a moment, and ``DownloadNotice`` opens beside it with the name, the site and the progress. With the sidebar hidden, ``DownloadLanding`` stands in the lower leading corner while the notice is open and leaves with it. Click it to show the sidebar. On iPhone and iPad the file has a button of its own above Tabs, so the address stays free for another page. It names the file, then shrinks to a ring until the file ends. The ring opens the list.

The notice opens again when the file is saved, with Show in Finder on Mac and a tap to open or share on iPhone and iPad. After a failure it offers Retry when the transfer can start again. Files that begin together share one notice. It stays 2.6 seconds after a start, 3.2 after saving and 6 after a failure. On Mac the time starts again when the pointer leaves it. On iPhone and iPad the news waits while someone types or answers a question. With the Downloads popover open there is no notice, because the list already shows the file. A download stopped by hand says nothing.

``DownloadTicket`` holds this state for each window and runs one timer only while a notice is open. ``DownloadsModel`` hands every start and end to one active window, once. A start older than 1.6 seconds is dropped, and an end waits until someone is back in Plume. VoiceOver hears each start and end once. With Reduce Motion nothing flies, and the notice fades.

### Completed files

Show in Finder selects a verified file. Drag a saved row to export a copy. Both actions check that the file is still regular and quarantined under its original directory. A moved file may no longer be available. No row opens an application by double-click. Programs, scripts and unknown formats remain quarantined. Their internal type check prevents automatic opening. A file that can run or install something, such as an app, installer, script, disk image or settings profile, says so in its row. Plume looks at the saved name and at how the content starts. Archives and documents get no such line, because it would appear on almost every file and lose its meaning.

Ordinary Release spaces keep up to 128 encrypted references in app preferences. Each ``DownloadReceipt`` holds the original server, a generated identifier, a safe filename, the folder that received the file and a caution flag. References saved before folder delivery have no folder and point to the app's own storage. The reference excludes the request path, query, cookies and resume data. Remove from List forgets one finished entry. Clear finished forgets eligible entries together. Neither action deletes saved files. Restored references have no request URL, so they offer Finder and removal only. Debug keeps its list in memory.

### Starting a transfer

On a trusted HTTPS main document, use **Save Image** or **Download Linked File** to start a fresh HTTPS GET through the active space’s Downloads list. A linked image can have two different destinations. Plume checks the clicked target and the originating document again at selection. The normal folder, proxy and quarantine rules still apply. These actions exclude inline data, blob URLs and frame-only targets. A generated file uses the separate website download flow.

The engine handles download links, PDF responses, attachments and unsupported types. A direct download link needs a trusted top-level source. A response needs a matching top-level link request. ``WebTransfer`` checks that WebKit attributed the download to the user and that it began as an HTTPS GET in the main frame. A redirect must remain an HTTPS GET. A WebKit policy interruption for the pending download keeps the previous page visible. Other errors still follow normal navigation recovery. An ordinary page load or restoration cannot automatically launch Preview. A PDF loaded directly from the address field can still display in WebKit.

### Files generated by a page

A verified HTTPS page can generate a file using a form submission or a local blob URL. The browser checks the source document and the transfer before choosing a destination. A blob must belong to the source origin. When the engine cannot verify the click, Plume asks. Save the file only if you requested it. The first answer is Cancel. Save and don’t ask again also trusts the site, and the arrow beside it has Save only this time. Changing the document or losing the permission to answer invalidates the question.

``DownloadTrust`` keeps the trusted sites of a space, up to 256 exact HTTPS authorities, in its encrypted record on this device. Private windows keep them in memory. Site information has Save files without asking to change the choice, Settings → Privacy → Sites on Mac and Site permissions on iPhone and iPad list the trusted sites once there is one, and Forget site takes it back. Trust covers ordinary files with a known ending. Apps, installers, scripts, disk images, settings profiles and files of an unknown kind always ask, and that question offers only Cancel and Save. After ten files in ten minutes without a question a tab asks again, also when the page loads itself again.

These transfers keep the usual filename and quarantine checks. Generated files never open automatically. Cancel stops the transfer. To request another copy, return to the site. Plume cannot pause and replay the submission or save its form body in a receipt.

### Choosing a folder

Settings → General → Downloads, the last section of General, chooses where completed files go. ``DownloadLocation`` holds one choice for every ordinary and private window. The default is the system Downloads folder, reachable through the sandbox's Downloads permission. Other… opens the system folder panel. Plume remembers that folder as a security-scoped bookmark and keeps access open while it runs, so Show in Finder can check files later. Settings reads the folder’s name from the bookmark. Launch looks for the folder in the background and doesn’t connect a network drive for it, so a drive that is away delays nothing. A download that needs the folder does connect it. Release remembers the choice. Debug keeps it in memory. UI test launches never deliver to your folders.

Ask where to save each download shows a save panel when a transfer starts. The transfer waits for your answer. Cancel cancels the download and removes its partial file. The panel can replace an existing file only after you confirm it there. The new file and the old one change places in one step. If another file took that name meanwhile, or the new file fails its last check, they change back. Plume removes the earlier file only after every check has passed. If it can’t go back to its place, Plume keeps both files, says so in the row and offers Show Earlier File in Finder.

Every transfer is still written to a fresh directory in the app's own storage first. Only after the file passes the quarantine and type checks below does ``DownloadLocation`` copy it to your folder. A copy on the same APFS volume is a clone. A drive without exclusive moves, such as one in exFAT, first gets an empty file with a free name, which the copy then replaces. Plume reads the quarantine back at the new place, then removes the staged copy and its empty directory. An existing name gets a number, such as `Notes 2.zip`. Partial, cancelled and failed files never reach your folder.

When the folder is missing or access was revoked, Plume asks where to save that file. Cancelling keeps it in the app's storage, where Show in Finder still finds it. The row says that the file was kept. Settings then explains that the folder could not be reached.

### Progress and recovery

``DownloadItem`` samples progress at most ten times a second while running. An unknown or invalid fraction clears the percentage. When byte counts are available, both lists update the rate once a second. ``DownloadRate`` divides bytes received over up to three recent intervals by the elapsed time. It resets when a count disappears or decreases, and on restart. It uses the progress loop’s clock without scheduling extra work.

Cancel stops the transfer, drops resume data and deletes its partial file only after the writer stops. It leaves the row and filename visible until you remove it. A failed cleanup stays visible and blocks removal. Remove Incomplete File tries again. A failed transfer that the server can’t continue removes its partial file at once. Completed files are never cancellation targets. Download Again starts a new row and keeps the previous entry and any saved file. It requires the original live tab in the same space. Cancelled rows remain in memory for this session.

On WebKit, Pause cancels the transfer and saves opaque resume data when available. WebKit reports no original request for a resumed download, so Plume accepts a missing one only with resume data from its own checked transfer. A different request is refused. Retry makes a new GET without copying page headers. If the transport refuses a new start, the original destination and resume information remain available. Both actions require the originating web view to still exist. A server without resume support requires a retry. A transfer keeps its original site label after a redirect. Resume data stays in memory. Quitting with unfinished transfers offers Cancel or Stop and Quit. Confirming stops remaining transfers, waits for verification and attempts to discard incomplete files. The next launch never resumes a transfer automatically.

### File safety

``DownloadFiles`` makes a new staging directory for each destination. The name keeps the website's readable name and extension, such as `Plume-main.zip`, so the file opens with the right app. Plume removes path separators, colons, control and direction-changing characters, leading dots and trailing dots, and limits the result to a single component. Without a usable extension the response type chooses one. The original suggestion, the final name, the type and the first bytes decide the caution flag. Quarantine stays the protection for programs and scripts: macOS checks them with Gatekeeper when you open them. A completed file must be regular and quarantined. The browser preserves existing quarantine, adds it when absent and reads it back before reporting success. On a verification error it attempts to remove only the failed regular file. Cleanup works through opened folders, never follows a link and removes the empty staging directory. A refusal to remove it is recorded on the item.

Automatic opening starts off in Settings → General → Downloads. Keep generated and private files manual. A PDF response also needs a PDF header to open automatically. This check identifies the format and cannot guarantee safe content. Only the system copy of Preview receives the file. A launch failure leaves the saved file available.

### Private downloads

Each private window owns its own sheet, available from File → Downloads even when empty. Only explicit HTTPS downloads use it. Verified files keep their quarantine and remain available in Finder. Plume removes the web address that Chromium can attach for Finder and Spotlight. The file’s name, content and quarantine mark remain and can still reveal the source. The browser does not archive private receipts or automatically open a PDF. Closing stops unfinished attempts, discards incomplete files and drops the list. Quit waits for pending cleanup. The ordinary list remains separate.

### Chromium transfers

For a linked file, Chromium checks the initiating HTTPS GET and its redirects. A request to download it again requires matching original and final URLs. The app chooses the destination and verifies the completed file through the same downloads model. Keep the tab open until it finishes. Pause and Resume wait for the native transfer’s state. A short-lived token identifies a single pause in memory. An unconfirmed stop cannot authorize partial-file removal. Download Again requires a one-use grant in the original live page. Chromium holds at most 128 grants per page and checks the exact HTTPS URL, page identity and proxy decision before accepting a new attempt. If the request expires or the page closes, use the original link again.

### Delivery and interrupted transfers

Keep the original file until a replacement has passed quarantine checks on the destination volume. Recheck the approved identity before replacing it. If a different file now occupies that path, withhold the replacement. A final identity check narrows the race with external writers. It cannot lock out an unrelated process. Revalidate receipts before opening the saved file. Cancel transfers affected by a policy change and require a fresh user action for a new request.
