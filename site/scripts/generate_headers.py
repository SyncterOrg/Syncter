#!/usr/bin/env python3
"""Post-build step for the static export: per-page CSP and short _headers.

Next.js static export emits inline theme and RSC payload scripts per page.
Cloudflare drops any header line longer than 2,000 characters, so the script
hashes are not put in `_headers`. Instead this script writes a short
`_headers` (long cache plus framing and hardening headers) and inserts a
`<meta http-equiv="Content-Security-Policy">` tag with the page's own script
hashes into every exported HTML file.

`bun run build` runs this automatically after `next build`:

    python3 site/scripts/generate_headers.py
"""

from __future__ import annotations

import base64
import hashlib
import re
import sys
from pathlib import Path

SITE = Path(__file__).resolve().parent.parent
OUT = SITE / "out"
PUBLIC_HEADERS = SITE / "public" / "_headers"

SCRIPT_RE = re.compile(r"<script(?![^>]*\bsrc=)(?![^>]*\btype=\"application/(?:ld\+json|json)\")[^>]*>(.*?)</script>", re.S)
META_RE = re.compile(
    r"<meta\s+http-equiv=\"Content-Security-Policy\"[^>]*>\s*", re.I
)
HEAD_OPEN_RE = re.compile(r"<head[^>]*>", re.I)
CHARSET_RE = re.compile(r"<meta\s+charset=\"[^\"]*\"\s*/?>", re.I)

HEADERS = """# Long cache for content-hashed Next.js assets.
/_next/static/*
  Cache-Control: public, max-age=31536000, immutable

# Apple wants JSON here, and the file has no ending that says so.
/.well-known/apple-app-site-association
  Content-Type: application/json

/*
  X-Content-Type-Options: nosniff
  Referrer-Policy: strict-origin-when-cross-origin
  Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()
  Content-Security-Policy: frame-ancestors 'none'; object-src 'none'; base-uri 'self'; form-action 'self'
"""


def page_policy(html: str) -> str:
    hashes: set[str] = set()
    for match in SCRIPT_RE.finditer(html):
        digest = hashlib.sha256(match.group(1).encode("utf-8")).digest()
        hashes.add("'sha256-" + base64.b64encode(digest).decode("ascii") + "'")
    script_src = " ".join(["'self'", *sorted(hashes)])
    return "; ".join(
        [
            "default-src 'self'",
            f"script-src {script_src}",
            "style-src 'self' 'unsafe-inline'",
            "img-src 'self' data: blob:",
            "font-src 'self'",
            "connect-src 'self'",
            "media-src 'self'",
            "worker-src 'self' blob:",
            "manifest-src 'self'",
            "object-src 'none'",
            "base-uri 'self'",
            "form-action 'self'",
        ]
    )


def main() -> int:
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else OUT
    html_files = sorted(root.glob("**/*.html"))
    if not html_files:
        print("no HTML files in out/; run next build first")
        return 1

    total_hashes = 0
    max_meta = 0
    for path in html_files:
        html = path.read_text(encoding="utf-8")
        html = META_RE.sub("", html)
        policy = page_policy(html)
        meta = '<meta http-equiv="Content-Security-Policy" content="' + policy + '">'
        max_meta = max(max_meta, len(meta))
        total_hashes += policy.count("'sha256-")
        if not HEAD_OPEN_RE.search(html):
            raise SystemExit(f"{path}: no <head> tag")
        if CHARSET_RE.search(html):
            updated = CHARSET_RE.sub(lambda m: m.group(0) + meta, html, count=1)
        else:
            updated = HEAD_OPEN_RE.sub(lambda m: m.group(0) + meta, html, count=1)
        path.write_text(updated, encoding="utf-8")

    PUBLIC_HEADERS.write_text(HEADERS, encoding="utf-8")
    (root / "_headers").write_text(HEADERS, encoding="utf-8")
    print(
        f"wrote CSP meta tags ({total_hashes} script hashes, longest {max_meta} chars) "
        f"for {len(html_files)} HTML files and a short _headers"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
