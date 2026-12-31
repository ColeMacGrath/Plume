# Command Bar

Search, enter a site or switch tabs with Command-T. Press Command-T again to dismiss the field. Clicking the Mac Start Page search field opens the same panel from the field’s position. A web destination then uses the blank tab you clicked. Reduce Motion skips the move.

## Overview

Up and Down change the highlighted row without replacing your text. Press Return to activate that row. An empty field opens the start page. Escape cancels. The title, source and site appear separately. The typed action comes first, as Search or Open address, then matching tabs in this window, closed pins, bookmarks, history and optional search phrases. A uniquely strong saved name or host label can highlight its pin or bookmark when at least three characters match exactly, or at least four start its name. Equally strong saved matches keep the typed action highlighted. Plume compares up to 32 bookmarks for this. If more could match, the typed action stays highlighted, because an equal match may be among the rest. Typed web addresses, history, ordinary tabs and suggestions never take over the highlight. Up and Down override the automatic choice until you edit the phrase again. If the highlighted row leaves the results, the highlight returns to the automatic choice. Private windows and Page text keep their own search behavior.

The native field editor keeps its text and selection as results arrive. Four local rows share the space below the typed action. When tabs, bookmarks and history each have distinct matches, you see up to two open tabs, one bookmark and one visit. If closed pins also match, one row is reserved for a pin. A pin matches its saved name, authority or URL path and only reopens on selection. Open tabs also match their authority or URL path. Query strings and fragments are excluded from the command bar’s address matches, including entries from the local library. A matching open destination takes precedence over a duplicate closed pin, including when its saved name supplied the strong match. A category without matches leaves room for the others. The command bar checks the first eight matches in each library collection and shows each destination once. Open tabs take priority over a duplicate bookmark or visit. Private windows only match their own tabs.

Text that looks like an address, a file path or a sign-in never goes to the search provider. A local name needs a slash, as in `nas/`, or the full `https://nas:5000`. Plume refuses a name with only a port, a path on this Mac and anything with a password. Other text is a search. A long site name in a row loses its beginning, so its registered domain stays visible.

### Search suggestions

Only the ordinary Command Bar can request Google suggestions for eligible input when Google is selected. Change Google suggestions in Settings → General. The App Store version asks once and hides the question after either answer. Keep shortcuts and other providers local until submission. When suggestions are enabled, Google may receive the phrase before Return. Plume waits 250 milliseconds after typing and allows short searches containing at least two words, with letters and spaces only. These words can still be sensitive. Turn the switch off to keep edits local. The switch, the provider and the window are checked again right before sending and before showing an answer, because another window can change them. On the Mac the start page and address fields send nothing as you type. On iPhone and iPad the address field is also the search field, so an eligible phrase counts there once the person allowed suggestions.

The isolated session requires TLS 1.3. The system and peer choose the key exchange. See <doc:Security>. The session refuses redirects and has no cookie, credential or cache store. A service reply must echo the phrase. Plume reads at most 32 KiB and offers up to three search completions. A suggestion always performs a Google search when confirmed. The provider gets no local results. Private windows send no suggestion requests. A submitted search can still use the selected provider.

### A word for Plume itself

``CommandBarView`` offers a typed phrase to its `intercept` closure before it becomes an address or a search. Only the word in ``GameWord`` uses this today. A chosen row always wins, and searching the text of open tabs never asks.

### Keyboard and appearance

On Mac, the panel grows and shrinks below the field as the number of results changes. Reduce Motion makes the resize immediate. Typing and moving the highlight stay responsive throughout.

The current document gives up keyboard input before the command field opens. The field requests focus inside its own window. If a covered load ends with focus on the window itself, the field requests it again. Another editor or button keeps focus. The shielded web view declines first responder even if loading finishes behind the command field. The covered document and its descendants leave the accessible reading order until dismissal. The search field stays at the same height as results change. Native questions dismiss the command bar. Increased contrast or reduced transparency supplies a solid surface.

### Search loaded tabs

Choose Page text in Command-T to search just this window. Switching modes clears the field. This mode has no web submission, history lookup or remote suggestions. Arrow keys move through matches six at a time. Return opens Find on the selected document if its identity still matches. Sleeping pages stay asleep.

A match means the phrase appeared in the scanned main document. Hidden styling and spacing can differ from native Find. The search skips embedded frames, forms, editors and content beyond the scan limit.

### Search destinations

Google starts as the default. Settings → General also offers DuckDuckGo and Brave Search. Type `:g`, `:d` or `:b` and a space before a phrase for a single search. Custom providers require a unique shortcut and an HTTPS template with one `%s` placeholder outside the authority. Check the displayed host. The provider receives the encoded phrase on submission. Unsupported shortcuts must stay local. Proxy policy can independently pause online suggestions.

If ``SearchProviders`` can’t read the saved choice, it searches nowhere and sends no suggestions. Addresses and shortcuts such as `:d` still work. The first search asks which engine to use in ``SearchEngineQuestion``. Plume doesn’t send the words by itself afterward, so search again. The unreadable choice stays stored until you pick another.
