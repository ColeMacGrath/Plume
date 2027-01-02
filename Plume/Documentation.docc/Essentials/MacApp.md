# A Good Mac App

What makes Plume feel at home on the Mac, beyond looking good.

## Overview

Plume has its own look, but it behaves like a Mac app. Read the matching page of Apple's Human Interface Guidelines before building any of this:
`AgentTools/plume apple design/human-interface-guidelines/<page>`.

### Windows

- Real system windows and their real red, yellow and green buttons, even though the content is custom. Moving, resizing, tiling, zooming, full screen,
  Mission Control, several displays and several Plume windows all work. No window is the main one: each has the pins, history and sync of its space.
- Size and place come back after quitting, and so do pinned sites, closed. If the display is gone, the window comes back where it can be seen.
- Command-comma opens one native Settings window at the last pane. Every new browser preference belongs there. Menu and sidebar shortcuts select the same controls. See <doc:SettingsFlow>.

The main scene lets macOS restore the window frame, following the system preference. The app keeps window identities separate from the saved tabs. See <doc:TabsFlow>.

### Menus and keyboard

- Every command is in the menu bar, in the order Mac users expect: Plume, File, Edit, View, then Plume's own, Window, Help.
- Commands that don't apply are dimmed, not hidden.
- Standard shortcuts keep their standard meaning. New ones only for things done often.
- Everything works with the keyboard alone, with a visible focus. The sidebar’s edge takes the Left and Right arrows, and VoiceOver reads it as a slider. Undo and redo work, including for closing a tab.
- Copy, paste, drag and drop, the Services menu and right-click menus work where a Mac user would try them.

### Text

- English and Spanish are supported. Native controls use Localizable.xcstrings and system permission descriptions use InfoPlist.xcstrings. Give each entry a note for translators. Never glue sentences together from pieces.
- Dates, numbers, sizes and lists use the system's format styles.
- Layout uses leading and trailing, and survives text that is twice as long.
- Words are short and plain. Buttons say what they do. An error says what happened and what to do next, close to the problem, without blame.
- Empty screens say what belongs there and how to start.

### Accessibility

- Every control has a name, a role and a value. Custom drawing gets them by hand: the shelf, the sidebar rows, the dividers.
- Never color alone. Text has a contrast of at least 4.5 to 1, over real wallpapers.
- Follow the system: Reduce Motion, Reduce Transparency, Increase Contrast, text size where macOS offers it, light and dark, accent color where it fits.
- Anything done by gesture, hover or drag has another way.
- Test with VoiceOver and Full Keyboard Access, not only with the automatic audit.

### Being a good guest

- Ask for a permission only when it's needed, and say why in one sentence.
- Respect Low Power Mode, Focus, Screen Time limits and the system proxy settings.
- Never change a system setting, start at login or become the default browser without asking.
- Remember choices. Don't ask twice, and don't nag.
- Don't lose work without saying so. Warn before quitting in the middle of a download. The table below is what a person can rely on.

| What happens | Tabs | Downloads and forms | Calls |
|---|---|---|---|
| Close a tab | Can be reopened from the same window | A page with unsent edits asks first | Ends with its tab |
| Close the last window of a space, or quit | Pinned sites come back closed. Other tabs are gone | Plume asks before it stops a download, and a stopped one can’t resume. Forms are gone | End without a question |
| An update installs | It waits for you to quit. Only Update and Restart asks to reopen the app | The same as quitting | The same as quitting |
| Plume or the Mac stops unexpectedly | macOS brings the windows back according to its own setting, each with its last saved tabs. They load when chosen | Partial downloads and forms are gone | End |
| Private windows | Nothing is ever saved | Finished files stay. The rest is gone | End |

Closing a window that isn’t the last one follows <doc:TabsFlow>. Quitting never asks about a call. Its row shows it until then, and Plume can’t see a call that only shares the screen, so a question would miss some.

### Every screen has these states

Empty, loading, partly loaded, full, very long, offline, error, and permission denied. Design each one. None may look like a mistake.
