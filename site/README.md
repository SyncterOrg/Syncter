# Syncter website

Static Next.js site plus Consumer and Developer docs (Fumadocs), served as
static assets on Cloudflare. There is no server code; docs search runs in the
browser against a static index.

## Stack

- Next.js `16.5.1` (App Router, TypeScript, `output: 'export'`)
- React `19.3.1`, Tailwind CSS `4.3.5`
- Fumadocs: `fumadocs-core` / `fumadocs-ui` `16.20.6`, `fumadocs-mdx` `16.1.3`
- Package manager: **bun** (`bun.lock` is committed)
- TypeScript `6.0.3` (pinned so `eslint-config-next` / typescript-eslint runs)

## Run, build, preview

```bash
cd site
bun install          # install dependencies from bun.lock
bun run dev          # local dev server at http://localhost:3000
bun run build        # static export to site/out/
bun run lint         # ESLint (Next core-web-vitals + TypeScript rules)
```

Preview the exported site:

```bash
python3 -m http.server 4173 --bind 127.0.0.1 --directory out
# open http://127.0.0.1:4173/
```

The search index is exported as `out/api/search`; the browser fetches
`/api/search`. Serve `out/` at the root, so that path resolves.

## Layout

```
site/
├── content/
│   ├── consumer/          Consumer docs collection (.mdx + meta.json)
│   ├── developer/         Developer docs collection (.mdx + meta.json)
│   └── changelog/         Changelog and blog entries (.mdx)
├── public/
│   ├── _headers           Short security and cache headers
│   ├── art/               H3 halftone SVGs + halftone marks (dark/light)
│   ├── icons/providers/   Provider marks
│   ├── og/                Static Open Graph images per page type
│   └── logo-black.svg, logo-white.svg, favicon.svg
├── scripts/
│   ├── generate_cli_docs.sh
│   ├── generate_headers.py  Post-build per-page CSP and _headers
│   └── generate_marks.py
├── src/
│   ├── app/               App Router: pages, docs, changelog, feed, sitemap, robots, search
│   ├── components/        Landing, pages, tone primitives, DotGlow, docs shell
│   ├── fonts/             Inter Variable (100–900), JetBrains Mono (400)
│   ├── lib/               Fumadocs source loaders, FigCraft math ports
│   └── theme/tone.css     Screen tone theme (the one file to replace)
├── next.config.ts
└── wrangler.jsonc         Cloudflare static-assets config (no credentials)
```

## Docs

Docs are two Fumadocs collections defined in `src/lib/source.ts` with the
`fumadocs-mdx/macro` API:

- **Consumer** — `/docs/consumer`, content in `content/consumer/`
- **Developer** — `/docs/developer`, content in `content/developer/`

Each collection has its own `meta.json`. `---Group name---` separators split
the sidebar into collapsible groups (Getting started, Everyday use, Account &
security, Help for Consumer; CLI reference, Sync server, FFI & Wasm,
Contributing for Developer). To add a page, create an `.mdx` file with `title`
and `description` frontmatter and add its slug to that set's `meta.json`. Page
hero art subjects and Developer role tags use the mappings in
`src/lib/source.ts`.

The docs shell is custom (`src/components/DocsSetLayout.tsx` and
`src/components/docs/`): a top nav with the Consumer / Developer switch, the
⌘K search trigger, theme toggle and Get early access button; a sidebar tree;
the article column with breadcrumb kicker, title, lede, git-based updated date,
read time, Consumer H3 hero art, prose, steps, Callout components, code blocks
with working Copy buttons, right-hand "On this page" TOC and previous / next
pager. The board is SO-DOC-A "Calm canvas" in
`design/figcraft/site_options.py` (`docs_*`).

Search uses `createFromSource(combinedSource)` in
`src/app/api/search/route.ts` with `dynamic = 'force-static'`. Each page is
tagged `consumer` or `developer`; the dialog loads the static index in the
browser and groups results under Consumer docs and Developer docs.

`site/scripts/generate_cli_docs.sh` regenerates the generated block of
`content/developer/cli.mdx` from the current `syncter --help` output; text
above the `{/* cli:generated:start */}` marker is hand-written.

## Theme

All colours, role colours, fonts, and Fumadocs variable mappings live in
`src/theme/tone.css`, derived from `design/figcraft/tone.py` (`DARK`/`LIGHT`,
`ROLE`) and the app's Inter Variable / JetBrains Mono files. Dark mode uses the `.dark`
class on `<html>` from `next-themes` (`defaultTheme: "system"`); the docs theme
toggle cycles System, Light, and Dark. Art files switch by CSS (`.art-light` /
`.art-dark`). The docs theme is SO-DOC-A "Calm canvas" from
`design/figcraft/site_options.py`.

## Art

- H3 illustrations: `python3 ../design/figcraft/export_site_art.py` writes
  `public/art/<subject>-<dark|light>.svg`.
- Halftone Syncter marks: `python3 scripts/generate_marks.py` writes
  `public/art/mark-<variant>-<dark|light>.svg` using the same dot math as
  `design/figcraft/tone.py`.

## Home page

`src/components/Landing.tsx` reproduces LH-1 "Sync lanes" from
`design/figcraft/landing_heroes.py` and `design/figcraft/tp_landing.py` at the
1440 desktop and 390 mobile frames (`src/app/landing.css` scales design pixels
with container units). Copy, sections, lane cards, activity pills, art, nav,
and footer follow the picked board. `/download`, `/security`, `/changelog`,
`/changelog/<slug>`, `/404.html`, `/feed.xml`, `/sitemap.xml` and `/robots.txt`
are built from the same theme. Between 701 and 1439 px the home page reflows
(`ResponsiveLanding`) instead of scaling the 1440 frame down.

## Static export checks

`bun run build` runs `next build` and then `python3 scripts/generate_headers.py`.
The script writes the short `_headers` (cache, nosniff, referrer, permissions
and `frame-ancestors 'none'`) and adds a per-page
`<meta http-equiv="Content-Security-Policy">` with that page's inline script
hashes to every exported HTML file. No manual post-build step is needed.

## Deploy to Cloudflare (not run here)

Hosting is Cloudflare static assets. No credentials are stored in this repo and
no deploy was run.

`wrangler.jsonc` is provided for Cloudflare Workers static assets: it serves
`./out` and uses `404-page` handling. Deploy with your Cloudflare-authenticated
CLI, for example:

```bash
cd site
bun run build
bunx wrangler deploy        # reads wrangler.jsonc; requires your Cloudflare login
```

If you deploy with Cloudflare Pages instead, `out/` is the upload directory:

```bash
bunx wrangler pages deploy out --project-name <project>
```

Pass any account/API credentials through your local CLI environment; do not
commit `.env` files or tokens.
