#!/usr/bin/env python3
"""Checks that every internal link and asset of the FinMusic website resolves, for a site served
locally (scripts/website/serve.py).

It loads the five pages, robots.txt and favicon.ico, and 404.html a second time through an address
that does not exist, two folders deep, which is how a host serves it. From each page it follows
every href, src, srcset entry and the og:image. Only 127.0.0.1 is ever requested; links to other
hosts are listed, not followed. Examples inside HTML comments are not treated as links.

Usage, with the site being served:
  python3 scripts/website/linkcheck.py http://127.0.0.1:8731/
  python3 scripts/website/linkcheck.py http://127.0.0.1:8733/finmusic/

The exit status is 0 when nothing failed. Standard library only.
"""
import re
import sys
import urllib.error
import urllib.request
from urllib.parse import urljoin, urlparse

if len(sys.argv) != 2:
    sys.exit("usage: python3 scripts/website/linkcheck.py <base address ending in />")
base = sys.argv[1]
if urlparse(base).hostname != "127.0.0.1" or not base.endswith("/"):
    sys.exit("the base address must be on 127.0.0.1 and end in /")


def get(url):
    assert urlparse(url).hostname == "127.0.0.1", url
    try:
        with urllib.request.urlopen(url, timeout=10) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as error:
        return error.code, error.read()


def references(page_url, html):
    html = re.sub(r"<!--.*?-->", "", html, flags=re.S)
    found = re.search(r'<base href="([^"]*)"', html)
    root = urljoin(page_url, found.group(1)) if found else page_url
    refs = set(re.findall(r'(?:href|src)="([^"]*)"', html))
    if found:
        refs.discard(found.group(1))
    for srcset in re.findall(r'srcset="([^"]*)"', html):
        refs.update(part.strip().split()[0] for part in srcset.split(","))
    refs.update(re.findall(r'<meta property="og:image" content="([^"]*)"', html))
    return root, sorted(refs)


ADDRESSES = [("index.html", 200), ("privacy.html", 200), ("support.html", 200), ("terms.html", 200),
             ("404.html", 200), ("no-such-folder/deeper/no-such-page", 404), ("robots.txt", 200), ("favicon.ico", 200)]
failures, checked, external = 0, set(), set()
for path, expected in ADDRESSES:
    url = urljoin(base, path)
    status, body = get(url)
    ok = status == expected
    failures += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {status} {url}")
    if not path.endswith((".html", "no-such-page")):
        continue
    root, refs = references(url, body.decode("utf-8"))
    for ref in refs:
        target = urljoin(root, ref).split("#")[0]
        if urlparse(target).hostname != "127.0.0.1":
            external.add(ref)
            continue
        if (url, target) in checked:
            continue
        checked.add((url, target))
        status, _ = get(target)
        if status != 200:
            failures += 1
            print(f"     FAIL {status} {ref} -> {target}")
print(f"{len(checked)} internal references checked from {len(ADDRESSES)} addresses; failures: {failures}")
print("links to other hosts (not followed):", ", ".join(sorted(external)) or "none")
sys.exit(1 if failures else 0)
