# Performance

What "top tier" means here, in numbers, and how to measure it.

## Overview

These are starting targets proposed during planning, not measurements. Step 0.2 records the first real numbers and step 8.2 the final ones.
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
