# Plume’s website

The pages at <https://colemacgrath.github.io/Plume/>, in plain HTML, CSS and JavaScript. No framework, no packages and no build step: the files in `site` are the files people get. The browser itself lives in the `main` branch, which shares no history with this one.

## See it

```
python3 -IB tools/serve.py
```

Then open <http://127.0.0.1:4180/Plume/>. The path is the same as on GitHub.

## Where things are

| Place | What it holds |
|---|---|
| `site/*/index.html` | The words of each page in English. `site/es` has the same pages in Spanish |
| `site/assets/css` | `tokens`, `base` and `layout`, then `components` and `scenes`. Later layers win |
| `site/assets/js/core` | Clock, spring and preferences. They know nothing about Plume |
| `site/assets/js/light` | The sky and the glass feather. `moments.js` lists the moments of the day |
| `site/assets/js/demo` | The playable iPhone, iPhone Duo and Mac window. `words.js` has their texts |
| `site/assets/js/ui` | The liquid menu, the arc at the side and the reading place |
| `tools` | The local server and the checks |

A new moment is an entry in `moments.js`, and a new gesture is one in `demo/scenes.js`. Nothing else changes.

## Check it

```
python3 -IB tools/check.py
git config core.hooksPath AgentTools/hooks
```

The first command checks links, both languages, sizes, the security policy and private data. The second runs it before each commit.

## Publish it

A push to `website` publishes the page. The workflow checks it first. Change the English and the Spanish page together, and the date in the privacy policy when its meaning changes.
