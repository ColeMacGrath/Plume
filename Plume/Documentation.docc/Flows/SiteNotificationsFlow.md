# Tab notifications

Watch a trusted page for an increase in its title's unread counter while the tab stays open.

## Overview

In an ordinary tab with JavaScript running, choose Tab notifications in Library. The card wraps the full verified host and shows how many of the twelve slots this space uses. Done has preferred focus. At capacity, stop another watcher to make room. The tab button announces its active status to VoiceOver. Choose Allow for this tab to ask macOS for alerts. Stop alerts removes that document's grant. Navigation, loss of trust, closing and a failed installation end it too. Up to twelve tabs can stay awake this way per space.

### What triggers an alert

An isolated observer checks the first text node of the existing title for a leading count such as (3) or [3]. Only an increase triggers a signal. Pages without a matching counter, pages that replace the title node and suspended web processes can miss alerts. This is local activity while browsing. It does not replace Web Push or run a service worker.

### What leaves the document

The system alert uses the verified site and a fixed description. No message text, website title or link is included. macOS can display the site on the lock screen. Plume asks macOS to remove pending and delivered alerts on revocation. This cannot retract an alert someone has seen. Debug never asks for authorization or sends a system alert. See <doc:Security>.
