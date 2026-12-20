# Downloads

An ordinary space can save a file from a clicked link and send a completed PDF to Preview.

## Overview

The window registry owns one ``DownloadsModel`` for the initial ordinary space. The sidebar button appears when the list has entries, including previous receipts, paused attempts and failures. The sidebar button opens a native popover with up to five downloads, prioritizing unfinished file reviews, transfer actions and a Show all downloads button. That button opens the full ordinary window or the current private window’s sheet. Opening either list loads saved receipts before showing them. Window → Downloads opens the ordinary list even when empty. Press Escape to dismiss the popover or the full window. A ring and the popover’s progress indicator show average progress for running transfers, counting unknown lengths as zero. The symbol bounces and an incoming file travels to the button once if the sidebar is visible in the active window and Reduce Motion is off. The app stores files under Downloads in its own Application Support folder. It has no permission to write to the public Downloads folder.

Done or Escape closes the list, including when there are no downloads to clear. Closing the list leaves its transfers running.

### Completed files

Show in Finder selects a verified file. Drag a saved row to export a copy. Both actions check that the file is still regular and quarantined under its original directory. A moved file may no longer be available. No row opens an application by double-click. A caution label marks unknown types, common executable headers and suspicious original extensions. It is possible to disguise active content.

Ordinary Release spaces keep up to 128 encrypted references in app preferences. Each ``DownloadReceipt`` holds the original server, a generated folder identifier, a safe filename and a caution flag. The reference excludes the request path, query, cookies and resume data. Clear finished forgets completed references without deleting files. Debug keeps its list in memory.

### Reviewing a file

After verifying quarantine, Plume asks whether to keep or discard a flagged file. Until you choose, the file has no saved receipt and cannot be dragged or revealed through the list. Keep file checks quarantine again and removes the copy if verification fails. Discard file removes the copy from the download directory. Closing the popover leaves the choice pending. Confirming quit or closing a private window discards unresolved files.

Settings → General → Downloads can keep future flagged files without asking in ordinary windows. Private windows always ask. Neither choice opens a flagged file automatically, even when the contents look like a PDF.

### Starting a transfer

The engine handles download links, PDF responses, attachments and unsupported types. A direct download link needs a trusted top-level source. A response needs a matching top-level link request. ``WebTransfer`` checks that WebKit attributed the download to the user and that it began as an HTTPS GET in the main frame. A redirect must remain an HTTPS GET. An ordinary page load or restoration cannot automatically launch Preview. A PDF loaded directly from the address field can still display in WebKit.

### Progress and recovery

``DownloadItem`` samples progress at most ten times a second while running. An unknown or invalid fraction clears the percentage. Pause cancels the transfer and saves WebKit’s opaque resume data when available. Retry makes a new GET without copying page headers. If the transport refuses a new start, the original destination and resume information remain available. Both actions require the originating web view to still exist. A server without resume support requires a retry. A transfer keeps its original site label after a redirect. Resume data stays in memory. Quitting with unfinished transfers offers Cancel or Stop and Quit. Confirming stops remaining transfers, waits for verification and attempts to discard incomplete files. The next launch never resumes a transfer automatically.

### File safety

``DownloadFiles`` makes a new directory for each destination. The file stem uses only a limited range of ASCII characters. The browser chooses the extension from the response type. Unrecognized content gets a download extension. A completed file must be regular and quarantined. The browser preserves existing quarantine, adds it when absent and reads it back before reporting success. On a verification error it attempts to remove only the failed regular file. A refusal to remove it is recorded on the item.

A PDF response also needs a PDF header to open automatically. This check identifies the format and cannot guarantee safe content. Only the system copy of Preview receives the file. A launch failure leaves the saved file available.

### Private downloads

Each private window owns its own sheet, available from File → Downloads even when empty. Only explicit HTTPS downloads use it. Verified files keep their quarantine and remain available in Finder. A downloaded file and its system metadata can reveal the source. The browser does not archive private receipts or automatically open a PDF. Closing stops unfinished attempts, discards incomplete files and drops the list. Quit waits for pending cleanup. The ordinary list remains separate.

### Chromium transfers

A Chromium download needs a user-initiated HTTPS GET and matching original and final URLs. The app chooses the destination and verifies the completed file through the same downloads model. Keep the tab open until it finishes. To restart a cancelled Chromium download, click the link again. The engine cannot resume it from WebKit data.
