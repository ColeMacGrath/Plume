"""Checks the site before a commit and before it is published. Python only, no packages."""
import gzip
import re
import sys
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
BASE = "/Plume/"
# The one address the owner chose for the public.
CONTACT = "MoisesCordova@softlutions.tech"
SECRETS = re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY|/Users/(?!Shared\b)[\w.-]+|\bgh[pousr]_\w{30,}|github_pat_\w{20,}")
EMAIL = re.compile(r"[\w.+-]+@[a-zA-Z][\w-]*\.[a-zA-Z][\w.]*\w")
LIMITS = {"index.html": (200, 60), "features/index.html": (200, 60), "versions/index.html": (120, 25), "security/index.html": (120, 25), "404.html": (120, 25)}  # kilobytes compressed: everything, JavaScript
PLAIN = (60, 20)
problems = []


def fail(where, what):
    problems.append(f"{where}: {what}")


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.links, self.loads, self.ids, self.meta, self.lang = [], [], set(), {}, None
        self.h1, self.scripts, self.title = 0, False, False
        self.feed(path.read_text())

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if "id" in a:
            if a["id"] in self.ids:
                fail("page", f"the id {a['id']} appears twice")
            self.ids.add(a["id"])
        if "style" in a or any(k.startswith("on") for k in a):
            fail("page", f"<{tag}> has an inline style or handler, which the security policy blocks")
        if tag == "html":
            self.lang = a.get("lang")
        if tag == "title":
            self.title = True
        if tag == "h1":
            self.h1 += 1
        if tag == "meta":
            self.meta[a.get("name") or a.get("http-equiv") or a.get("property")] = a.get("content")
        if tag == "a" and "href" in a:
            self.links.append(a["href"])
        if tag == "img" and "alt" not in a:
            fail("page", f"picture without alt: {a.get('src')}")
        if tag == "link" and a.get("rel") in ("stylesheet", "modulepreload", "preload", "icon"):
            self.loads.append(a["href"])
        if tag == "link" and a.get("rel") == "apple-touch-icon":  # Loaded only when someone keeps the page.
            self.links.append(a["href"])
        if tag in ("script", "img", "model", "source") and "src" in a:
            self.loads.append(a["src"])


def local(page, address):
    """The file behind an address, or None for another website."""
    address = address.split("#")[0].split("?")[0]
    if re.match(r"[a-z]+:|//", address):
        return None
    if address.startswith("/"):
        if not address.startswith(BASE):
            fail(page, f"{address} misses {BASE}")
        target = SITE / address[len(BASE):]
    else:
        target = page.parent / address if address else page
    target = target.resolve()
    return target / "index.html" if target.is_dir() else target


def imports(script, seen, live):
    if script in seen or not script.exists():
        return
    seen.add(script)
    # A page without a live device never asks for the code that main.js loads later.
    pattern = r"""(?:from|import)\s*\(?\s*['"](\.[^'"]+)['"]""" if live else r"""(?:from|import)\s*['"](\.[^'"]+)['"]"""
    for name in re.findall(pattern, script.read_text()):
        target = (script.parent / name).resolve()
        if not target.exists():
            fail(script.relative_to(ROOT), f"imports a missing file {name}")
        imports(target, seen, live)


def shared(text, tag):
    found = re.search(rf"<{tag}\b.*?</{tag}>", text, re.S)
    # Only the current page and the link to the other language may differ.
    return re.sub(r'\s*aria-current="page"|<a class="tongue.*?</a>', "", found.group(0)) if found else None


def size(files):
    return sum(len(f.read_bytes()) if f.suffix == ".woff2" else len(gzip.compress(f.read_bytes())) for f in files) / 1024


pages = sorted(SITE.rglob("*.html"))
frames = {}
for path in pages:
    name = path.relative_to(SITE).as_posix()
    page = Page(path)
    text = path.read_text()
    if not page.lang or not page.title or page.h1 != 1:
        fail(name, "needs a language, a title and exactly one h1")
    if not page.meta.get("description") or "viewport" not in page.meta:
        fail(name, "needs a description and a viewport")
    policy = page.meta.get("Content-Security-Policy") or ""
    if "default-src 'none'" not in policy or "unsafe" in policy:
        fail(name, "needs the strict security policy")
    for address in page.links + page.loads:
        target = local(path, address)
        if target is None:
            if address in page.loads:
                fail(name, f"loads something from another website: {address}")
            continue
        if not target.exists():
            fail(name, f"leads nowhere: {address}")
        elif "#" in address and target.suffix == ".html":
            if address.split("#")[1] not in Page(target).ids:
                fail(name, f"no such place: {address}")
    loaded = {local(path, a) for a in page.loads} - {None}
    scripts = set()
    for script in [f for f in loaded if f.suffix == ".js"]:
        imports(script, scripts, re.search(r'class="(?:phone|duo|mac)"', text))
    everything, js = size({path} | {f for f in loaded if f.exists()} | scripts), size(scripts)
    limit = LIMITS.get(re.sub(r"^es/", "", name), PLAIN)
    print(f"{name:28} {everything:6.1f} KB, JavaScript {js:5.1f} KB")
    if everything > limit[0] or js > limit[1]:
        fail(name, f"is over its budget of {limit[0]} KB with {limit[1]} KB JavaScript")
    if name != "404.html":
        for tag in ("header", "footer"):
            frames.setdefault((page.lang, tag), {})[name] = shared(text, tag)
for (lang, tag), found in frames.items():
    if len(set(found.values())) > 1:
        fail(lang, f"<{tag}> differs between {', '.join(found)}")

if (SITE / "es").exists():
    both = [{p.relative_to(r).as_posix() for p in r.rglob("*.html") if r != SITE or "es" not in p.relative_to(SITE).parts[:1]}
            - {"404.html"} for r in (SITE, SITE / "es")]
    for missing in sorted(both[0] ^ both[1]):
        fail(missing, "exists in one language only")

for path in ROOT.rglob("*"):
    parts = path.relative_to(ROOT).parts
    if not path.is_file() or parts[0] in (".git", ".claude") or "__pycache__" in parts or path.name == ".DS_Store":
        continue
    if path.is_symlink():
        fail(path.name, "is a link to another file")
    data = path.read_bytes()
    if b"\0" in data[:8000]:
        if path.suffix not in (".woff2", ".png", ".webp", ".avif", ".jpg", ".usdz", ".ico"):
            fail(path.name, "is an unexpected binary file")
        continue
    where = path.relative_to(ROOT).as_posix()
    content = data.decode()
    if SECRETS.search(content) and where != "tools/check.py":
        fail(where, "may contain a secret or a private path")
    for found in EMAIL.findall(content):
        if found != CONTACT and not where.endswith("OFL.txt"):
            fail(where, "contains another email address")
    if path.suffix == ".css":
        for address in re.findall(r"url\(['\"]?([^'\")]+)", content):
            if re.match(r"https?:|//", address):
                fail(where, f"loads something from another website: {address}")
            elif not address.startswith(("data:", "#")) and not (path.parent / address).resolve().exists():
                fail(where, f"misses {address}")

if problems:
    sys.exit("\n".join(["", *dict.fromkeys(problems)]))
print(f"{len(pages)} pages are ready.")
