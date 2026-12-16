# Performance

What "top tier" means here, in numbers, and how to measure it.

## Overview

These are starting targets proposed during planning. The measurements are below, and step 8.2 records the final ones.
If a target proves wrong, show the owner the measurement and propose a new one. Measure a Release build on the owner's Mac.

| What | Target | How |
|---|---|---|
| Launch to a usable start page | Under 0.4 s warm, about one Dock bounce | `os_signpost` interval, `xctrace` App Launch |
| Switching to an open tab | Next frame, never over 100 ms | Signpost interval |
| Command bar after Command-T | Under 50 ms | Signpost interval |
| Anything blocking the main thread | Nothing over 100 ms. Investigate from 33 ms | `xctrace triage --style hangs` |
| Animations | No dropped frames at the display's full rate | Animation Hitches template |
| Idle, with a quiet page | Near 0% CPU from Plume itself, no repeating timers | Activity Monitor, `xctrace` |
| Asleep tabs | No web process | Count processes |
| Memory | Plume's own process stays flat after opening and closing 50 tabs | `xctrace` Allocations |

### Measured so far

All on an M1 Max with macOS 27.3, from a Release build with every protection on. The Mac's screen was unlocked unless the row says otherwise.

| Date | What | Result | How |
|---|---|---|---|
| 16 December 2026 | Launch of the empty app | 270 ms, from 256 to 290 ms. That meets the target for an empty app | `xctrace` App Launch, from the start of the process until it runs in the foreground, 12 runs after one that isn't counted |
| 16 December 2026 | The same launch, without Instruments | 278 ms, middle half 266 to 287 ms | Asking macOS to open it until the window is on screen, 16 runs |
| 16 December 2026 | Idle, window untouched | No processor time at all from 30 to 130 seconds after launch, and no wake-ups from idle | `proc_pid_rusage`, 2 runs |
| 16 December 2026 | Memory | 20 MB after launch, 37 MB from about 30 seconds on | Physical footprint, 16 runs for the first number and 2 for the second |
| 16 December 2026 | Launch with the app icon added | 265 ms, from 252 to 278 ms. Without the icon, in the same session: 265 ms, from 255 to 273 ms | `xctrace` App Launch, 12 runs each after one that isn't counted |
| 16 December 2026 | Size of the app on disk | 2.3 MB. The icon is 2 MB of it | `du` |

`xctrace` App Launch is the one that judges the launch target. The other one compares versions of the app, because it is quick to repeat.

The 17 MB that appear once, between 10 and 30 seconds after launch, aren't a leak. They stay flat afterwards, they also appear with every protection off,
and the number of live objects doesn't grow. Most likely they are the picture AppKit takes of the window to restore it later: Apple's `malloc_history` shows AppKit
taking one, and a window this size needs about that much. <doc:Security> says what that means for private windows.

The first launch after another version of Plume ran is about 110 ms slower and never counts. Measure one version several times in a row: an earlier
Instruments run switched versions each time and showed 400 ms.

The cost of Apple's Enhanced Security was measured on its own: see <doc:xcode-security-settings>.

### Rules

- Read Apple's `xctrace` skill, starting with its overview, before profiling. Read `swiftui-specialist` before any interface work.
- Nothing runs when nothing happens: no polling, no repeating timers, no endless animations.
- Disk, database, icon decoding and search run off the main thread, and can be cancelled.
- Views get only the values they show. Lists use stable identities.
- Never resize a live page during an animation, and never blur over a playing video. Animate a snapshot, then swap the page in.
- Use `GlassEffectContainer` when several glass pieces are on screen: Apple recommends it for rendering speed.
- Respect Low Power Mode and the visible state of the window.
- `tools/step check-deep` runs the tests with Apple's Thread and Address Sanitizers, which find races and memory errors. Check for leaks with Instruments
  when a step creates web views, windows or long tasks.
- A claim needs a number: what was measured, how, how many runs, and the result before and after.
