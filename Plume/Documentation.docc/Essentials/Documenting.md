# Documenting

How code and this catalog are documented, the way Apple and Swift ask for it.

## Overview

Documentation is part of every change, not a task for later. A change is unfinished while its comments or its article still describe the old
behavior. The rules below come from Apple's pages on writing documentation in Xcode, the DocC guides on swift.org and Swift's API Design
Guidelines, read in December 2026. When those change, they win.

There are two places, and each has its own job:

| Place | Explains |
|---|---|
| `///` comments in the code | One declaration: what it does, its limits and its errors |
| Articles in this catalog | How the pieces work together, and why they were built that way |

### What needs a comment

Apple asks apps to document their internal and public symbols, and Swift asks for a comment on every declaration. In Plume:

- **Always:** every type, property, method, initializer, enum case and protocol requirement that isn't `private`.
- **Private declarations:** when the name alone doesn't tell the whole story.
- **Not needed:** a view's `body`, and a method that only fulfills a documented protocol requirement without adding behavior.
- **Tests:** the name is a sentence that says what is being proved, such as `The keyboard opens another window`. Shared helpers get a comment like any other code.

If something is hard to describe in simple words, the design is probably wrong. Fix the design first.

### The summary

The first line is the most important one, and often the only one needed.

- One sentence fragment that ends with a period, ideally 150 characters or fewer.
- Plain text: no links, no symbol names, no jargon.
- It adds something the name doesn't say.

| Declaration | The summary says |
|---|---|
| Method or function | What it does and what it returns: "Returns…", "Removes…" |
| Initializer | What it creates: "Creates…" |
| Subscript | What it accesses: "Accesses…" |
| Everything else | What it is: "The tab that…" |

### The rest of the comment

After a blank `///` line, add only what a reader needs, in this order:

1. **Discussion**, in full sentences. For a property: how it affects its parent, its units, and its default or allowed values. For a method: how to use it,
   its side effects, and whether it is slow or asynchronous. Say why, not what the next line of code does.
2. **Parameters**, each on its own, by its internal name, with the allowed range.
3. **Returns**, including when the result is `nil`.
4. **Throws**, with each error and what causes it.
5. **Complexity**, for a computed property that isn't constant time.

```swift
/// Opens an address in this tab and keeps the current page until the new one arrives.
///
/// Only web addresses open. The address shown to the person changes when the page is
/// committed, not when loading starts, so a slow site can't pretend to be another one.
///
/// - Parameter address: The address to open. Plain HTTP is upgraded when the site allows it.
/// - Returns: The navigation to follow, or `nil` when the tab was closed meanwhile.
/// - Throws: ``AddressError/unsupportedScheme`` if the address isn't a web address.
func open(_ address: URL) throws(AddressError) -> Navigation?
```

- Use `///`. DocC also reads `/** */`, but Plume uses one form everywhere.
- In the discussion, name other symbols with double backticks, so DocC links them and notices when they disappear. Use single backticks for
  Apple's symbols, for `private` ones, which have no page to link to, and for code.
- Use `> Important:`, `> Warning:` or `> Note:` only for what would hurt to miss.
- `//` is for notes about the implementation. It never replaces a documentation comment.
- A workaround names the system bug, the version where it was seen, and how to tell it's gone.

### This catalog

- **`Plume.md`** is the landing page. Its title is the module's name as a symbol link. It stays under a screen long, and its Topics section leads
  to everything else. Groups have names that are clear, unique and don't overlap, with the most important first.
- **Every article** has a title, a summary of one sentence, then `## Overview`. All later headers use `###`. Every article is linked from a group.
- **Every flow** has `Flows/<Flow>Flow.md`: what it does for the owner, how it works, and why. It names the flow's main types as symbol links in the text.
- **An extension file** continues a symbol's comment when the comment would bury the code: long examples, or a type with many members that needs
  its own groups. Its title is the symbol link. It sits beside the flow's article, named after the symbol.
- **Code listings** name their language and indent with spaces. Folder trees and drawings have no language. A list has at least two items.
- **Tutorials** aren't needed: they teach other developers, and Plume has one.

### With every change

1. Update the comment of each symbol you touched, in the same edit.
2. Search this catalog for each symbol and each behavior you changed. Update every article that mentions it.
3. Remove what is no longer true. A wrong sentence is worse than a missing one.
4. New flow, shared system or decision: add or extend its article and link it from its group.
5. Build the documentation with no warnings. A warning usually means a link to something that was renamed or removed.

`tools/step check` does the last one for you. It builds the documentation with warnings as errors, and lists every declaration in the app that isn't
`private` and has no comment. It skips what the compiler adds by itself, a view's `body`, and members that fulfill a protocol requirement. It can't tell
whether a comment is true or useful: the review judges that.

### Privacy

This catalog and the comments are public. Follow <doc:Repository>: no names, real sites or paths, and no weakness that isn't fixed yet.
