# Website instructions

- Everything in `site` is public. Never add names, home paths, team identifiers or an email address other than the one in Support.
- Plain HTML, CSS and JavaScript. No packages, build step, inline styles, inline scripts, cookies, analytics or requests to other websites. The security policy in each page enforces this.
- Every page must work without JavaScript and without WebGL. Respect Reduce Motion, Reduce Transparency, Increase Contrast, light and dark, keyboard and large text.
- Every statement about privacy, security or features must be true in the app’s code. Read `Plume/Documentation.docc` on `main` first. Name the version when only one has the feature.
- Change both languages together. Header and footer are the same on every page.
- Run `python3 -IB tools/check.py` and look at the page before a commit. Never skip the hook, never push without the owner’s yes, and leave tool credits out of commit messages.
