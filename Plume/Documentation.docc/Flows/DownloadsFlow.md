# Downloads

An ordinary space can save a file from a clicked link and send a completed PDF to Preview.

## Overview

The window registry owns one ``DownloadsModel`` for the initial ordinary space. The list and restart information live in memory. The Downloads button in the sidebar toggles a read-only panel above the button with the originating site and state, or a message when the list is empty. Press Escape while the panel has focus to close the panel. Transfer controls and a Finder shortcut are still to come. The app stores files under Downloads in its own Application Support folder. It has no permission to write to the public Downloads folder.

### Starting a transfer

The engine handles download links, PDF responses, attachments and unsupported types. A direct download link needs a trusted top-level source. A response needs a matching top-level link request. ``WebTransfer`` checks that WebKit attributed the download to the user and that it began as an HTTPS GET in the main frame. A redirect must remain an HTTPS GET. An ordinary page load or restoration cannot automatically launch Preview. A PDF loaded directly from the address field can still display in WebKit.

### Progress and recovery

``DownloadItem`` samples progress at most ten times a second while running. An unknown or invalid fraction clears the percentage. Pause cancels the transfer and saves WebKit’s opaque resume data when available. Retry makes a new GET without copying page headers. If the transport refuses a new start, the original destination and resume information remain available. Both actions require the originating web view to still exist. A server without resume support requires a retry. A transfer keeps its original site label after a redirect.

### File safety

``DownloadFiles`` makes a new directory for each destination. The file stem uses only a limited range of ASCII characters. The browser chooses the extension from the response type. Unrecognized content gets a download extension. A completed file must be regular and quarantined. The browser preserves existing quarantine, adds it when absent and reads it back before reporting success. On a verification error it attempts to remove only the failed regular file. A refusal to remove it is recorded on the item.

A PDF response also needs a PDF header to open automatically. This check identifies the format and cannot guarantee safe content. Only the system copy of Preview receives the file. A launch failure leaves the saved file available.
