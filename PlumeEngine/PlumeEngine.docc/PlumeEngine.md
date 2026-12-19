# ``Plume_Engine``

Plume's isolated Chromium engine process, started on demand through `PlumeEngine.xpc`.

## Overview

`Plume Engine` runs Chromium Embedded Framework outside Plume's App Sandbox with the Hardened Runtime while its renderer, GPU, and utility helpers run in Chromium's own Seatbelt sandbox. Only Plume, signed by the same developer team with its exact bundle identifier, may connect over XPC.

Every request context defaults to fail-closed proxy enforcement until Plume supplies its validated zero-DNS PAC script, WebRTC UDP policy, DNS-over-HTTPS policy, and IO-thread kill-switch state.
