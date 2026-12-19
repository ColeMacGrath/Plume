# Floating video

Use the current browser window as a compact player with the verified site in native hover controls.

## Overview

Start a video on a secure website in an ordinary, unsplit window. Choose Float video window from Page. Plume checks playback and asks the active main document to expand a playing video. AppKit places the window in the lower corner of the current display. Hover over the movie to see the site and controls. The controls also appear for keyboard focus or VoiceOver. Space pauses or resumes the same video. A failed playback request returns to the original window. Restore window or Escape brings back the browser. With Reduce Motion, the window changes position immediately.

### Boundaries

This keeps one browser window occupied. The whole document remains live and may still use resources. Plume neither downloads a second stream nor transfers credentials to another player. Some sites, protected players and embedded frames cannot expand. A page can cover or change its own content. The compact page does not accept interaction. The site and restore button are native controls over the video. The app checks the selected element when the pointer enters or you use playback controls. It does not poll. Navigation, lost trust or tab teardown ends the presentation.

### Support

The public WebKit configuration switch for Picture in Picture has no macOS listing. This compact window does not depend on that switch. Playback on streaming sites still needs hands-on verification.
