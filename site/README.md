# Syncter website

Static Next.js site plus the Guide and Developer docs (Fumadocs), served as
static assets on Cloudflare. There is no server code; docs search runs in the
browser against a static index.

## Stack

- Next.js `16.5.3` (App Router, TypeScript, `output: 'export'`)
- React `19.3.1`, Tailwind CSS `4.3.5`
- Fumadocs: `fumadocs-core` / `fumadocs-ui` `17.0.7`, `fumadocs-mdx` `16.1.7`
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
│   ├── guide/             Guide collection (.mdx + meta.json)
│   ├── developer/         Developer docs collection (.mdx + meta.json)
│   └── changelog/         Changelog and blog entries (.mdx)
├── public/
│   ├── _headers           Short security and cache headers
│   ├── art/               H3 halftone SVGs + halftone marks (dark/light)
│   ├── icons/providers/   Provider marks
│   ├── og/                Static Open Graph images per page type
│   ├── screens/           Pictures of the app: hero and guide steps
│   ├── tutorials/         Walkthroughs (AVIF, GIF for old browsers) and their still pictures
│   └── logo-black.svg, logo-white.svg, favicon.svg
├── scripts/
│   ├── build_media.sh       Draws screens/ and tutorials/ from the real app
│   ├── generate_cli_docs.sh
│   └── generate_headers.py  Post-build per-page CSP and _headers
├── src/
│   ├── app/               App Router: pages, docs, changelog, feed, sitemap, robots, search
│   ├── components/        Landing, shared parts (header, footer, buttons), docs shell
│   ├── fonts/             Inter Variable (100–900), JetBrains Mono (400)
│   ├── lib/               Fumadocs source loaders, role classes, dot patterns
│   └── theme/tone.css     Screen tone colours, light and dark (the one file to replace)
├── next.config.ts
└── cloudflare.config.ts   Cloudflare name, domains and static assets (no credentials)
```

## Docs

Docs are two Fumadocs collections defined in `src/lib/source.ts` with the
`fumadocs-mdx/macro` API:

- **Guide** — `/docs/guide`, content in `content/guide/`
- **Developer** — `/docs/developer`, content in `content/developer/`

Each collection has its own `meta.json`. `---Group name---` separators split
the sidebar into collapsible groups (Getting started, Everyday use, Account &
security, Help for Guide; CLI reference, Sync server, FFI & Wasm,
Contributing for Developer). To add a page, create an `.mdx` file with `title`
and `description` frontmatter and add its slug to that set's `meta.json`. Page
hero art subjects and Developer role tags use the mappings in
`src/lib/source.ts`.

The docs shell is custom (`src/components/DocsSetLayout.tsx` and
`src/components/docs/`): a top nav with the Guide / Developer switch, the
⌘K search trigger, theme toggle and Get early access button; a sidebar tree;
the article column with breadcrumb kicker, title, lede, git-based updated date,
read time, Guide H3 hero art, prose, steps, Callout components, code blocks
with working Copy buttons, right-hand "On this page" TOC and previous / next
pager.

Search uses `createFromSource(combinedSource)` in
`src/app/api/search/route.ts` with `dynamic = 'force-static'`. Each page is
tagged `guide` or `developer`; the dialog loads the static index in the
browser and groups results under Guide and Developer docs.

`site/scripts/generate_cli_docs.sh` regenerates the generated block of
`content/developer/cli.mdx` from the current `syncter --help` output; text
above the `{/* cli:generated:start */}` marker is hand-written.

Diagrams are data in `src/lib/diagrams.ts`, drawn by `src/components/docs/Diagram.tsx`.
A page shows one with `<Diagram name="system-map" />`. Change a diagram together with
the code it describes.

## Theme

All colours, role colours, fonts, and Fumadocs variable mappings live in
`src/theme/tone.css`, with the values of the app's `MonoTokens` and the app's Inter Variable / JetBrains Mono files. Dark mode uses the `.dark`
class on `<html>` from `next-themes` (`defaultTheme: "system"`); the docs theme
toggle cycles System, Light, and Dark. `src/components/ThemeImage.tsx` shows the light
or the dark version of a picture.

## Styling

Components are styled with Tailwind classes. `src/app/globals.css` gives the theme its
names, so use those and not raw values:

- Colours: `bg-surface`, `text-muted`, `text-cloud`, `bg-tile-cloud`. They follow the theme.
- Widths: `tablet` 701 px, `laptop` 901, `desktop` 1100, `wide` 1200, `board` 1440.
  `max-tablet:` is a phone.
- Shapes that repeat: `caps` (small capitals), `panel` (a card), `dotted-line`.

Tailwind only finds whole class names: write `ROLE_TEXT[role]` (`src/lib/roles.ts`), not
`text-${role}`. Two files hold plain CSS, because classes cannot reach what they style:
`src/app/prose.css` (text from Markdown) and `src/app/landing-motion.css` (animations).

## Art

The halftone SVGs in `public/art/` (`<subject>-<dark|light>.svg` and
`mark-<variant>-<dark|light>.svg`) are drawn with the design tools, which are
kept outside this repository. Treat them as finished images.

## Home page

`src/components/Landing.tsx` is one page for every width. Its plain classes are the phone
design (390 px), `board:` is the computer design (1440 px), and `tablet:` and `laptop:` are
the widths between them. `/download`, `/security`, `/changelog`, `/changelog/<slug>`,
`/404.html`, `/feed.xml`, `/sitemap.xml` and `/robots.txt` are built from the same theme.

`src/app/landing-motion.css` holds its animations and `src/components/Motion.tsx` runs
them. Things rise from below and zoom in, never sideways:

- A scene (`data-scene`) follows the scroll position, so it runs backwards when you scroll
  up. Motion.tsx gives it `--p`, from 0 to 1, and the CSS says what moves (`rise`, `part`).
  A `pinned` scene stays on the screen for `--room` more scroll while it plays: the hero
  and, on a computer, the two lanes and the three steps. On a phone the steps are a stack.
- Text and pictures (`data-reveal`) make an entrance each time they come into view. A
  heading rises word by word, so its text goes in `<Words>`.

With reduced motion, or without scripts, the page is finished and still.

## Static export checks

`bun run build` runs `next build` and then `python3 scripts/generate_headers.py`.
The script writes the short `_headers` (cache, nosniff, referrer, permissions
and `frame-ancestors 'none'`) and adds a per-page
`<meta http-equiv="Content-Security-Policy">` with that page's inline script
hashes to every exported HTML file. No manual post-build step is needed.

## Deploy to Cloudflare

`syncter.com` is the Cloudflare Worker `syncter-site`, which only serves the
files in `out/`. `cloudflare.config.ts` holds its name, domains and 404
handling.

`.github/workflows/site.yml` deploys it after each change to `site/` on `main`.
To deploy by hand:

```bash
cd site
bun run build
bunx cf auth login               # once
bunx cf deploy ./out --dry-run   # shows what would be uploaded
bun run deploy
```

`cf` runs on Node.js 22.18 or later. Never commit API tokens; the workflow reads
them from the repository secrets `CLOUDFLARE_API_TOKEN` and
`CLOUDFLARE_ACCOUNT_ID`.
