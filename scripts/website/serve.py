#!/usr/bin/env python3
"""Local preview server for the FinMusic website (the folder website/).

It serves one folder on 127.0.0.1 only and tells the browser not to cache, so an edited file always
shows. It imitates two things a static host does:

  * an address that does not exist gets the folder's 404.html with status 404, at any depth;
  * with --headers, the "/*" rules of the folder's _headers file are sent with every response.

Files whose names start with "_" (such as _headers) are not served. With --prefix the folder is
served only below that path, to check that the site works under a sub-path (docs/WEBSITE.md, § 6).

Usage, from the repository root:
  python3 scripts/website/serve.py website 8731
  python3 scripts/website/serve.py website 8731 --headers
  python3 scripts/website/serve.py <a copy of website> 8733 --prefix /finmusic --headers

Standard library only. Stop it with Control-C.
"""
import argparse
import io
import os
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

parser = argparse.ArgumentParser(description="Preview the FinMusic website on 127.0.0.1.")
parser.add_argument("folder", help="the folder to serve, for example website")
parser.add_argument("port", type=int, help="the port on 127.0.0.1, for example 8731")
parser.add_argument("--prefix", default="", help="serve the folder only below this path, for example /finmusic")
parser.add_argument("--headers", action="store_true", help='send the "/*" rules of the folder\'s _headers file')
options = parser.parse_args()

folder = os.path.abspath(options.folder)
prefix = options.prefix.rstrip("/")


def site_wide_headers(path):
    """The Name: value lines under the "/*" rule of a _headers file."""
    found, active = [], False
    with open(path, encoding="utf-8") as lines:
        for line in lines:
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            if not line[0].isspace():
                active = line.strip() == "/*"
            elif active:
                name, value = line.strip().split(":", 1)
                found.append((name.strip(), value.strip()))
    return found


extra_headers = site_wide_headers(os.path.join(folder, "_headers")) if options.headers else []


class Handler(SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def translate_path(self, path):
        if prefix:
            if path == prefix or path.startswith((prefix + "/", prefix + "?")):
                path = path[len(prefix):] or "/"
            else:
                path = "/__outside_the_prefix__"    # nothing is served outside the prefix
        return super().translate_path(path)

    def send_head(self):
        path = self.translate_path(self.path)
        if os.path.isdir(path):
            path = os.path.join(path, "index.html")
        if os.path.basename(path).startswith("_") or not os.path.isfile(path):
            not_found = os.path.join(folder, "404.html")
            if os.path.isfile(not_found):
                with open(not_found, "rb") as page:
                    body = page.read()
            else:
                body = b"Not found"
            self.send_response(404)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            return io.BytesIO(body)
        return super().send_head()

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        for name, value in extra_headers:
            self.send_header(name, value)
        super().end_headers()


print(f"Serving {folder} at http://127.0.0.1:{options.port}{prefix}/  (Control-C stops it)")
ThreadingHTTPServer(("127.0.0.1", options.port), partial(Handler, directory=folder)).serve_forever()
