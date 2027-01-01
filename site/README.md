# Tabless website

The [Tabless website](https://tabless.dev/) has English and Russian home pages,
downloads, six practical guides in each language and a shared 404 page.
[Redirects](astro.config.mjs) keep earlier links to features and individual manuals useful.

Check changes to public claims against the [verification guide](PROMISES.md).
Keep both languages, [llms.txt](public/llms.txt) and the [main README](../README.md) consistent.

## Stack

- **Astro 7**, static output. **GSAP** (ScrollTrigger) and **Lenis** for the scroll scenes; both respect
  `prefers-reduced-motion`.
- Fonts are self-hosted via `@fontsource` (Golos Text, JetBrains Mono). The site makes no third-party
  requests, runs no analytics and sets no cookies — an e2e test fails if a page requests another host.
- Desktop screenshots use fictional data. The capture list and Git scene run in the
  browser without connecting to a tracker or saving changes.

## Where things are

| What | Where |
|---|---|
| Home and download copy, ru + en | `src/data/i18n.ts` (runtime strings of the capture demo: `src/scripts/landing.ts`) |
| The repository name (download links, releases API, source links) | `REPO` in `src/lib/site.ts`; the Pages path is `base` in `astro.config.mjs` |
| Download files and sizes | GitHub’s latest stable release at build time (`src/lib/github.ts`), falling back to the official release page if its file list is incomplete or unavailable |
| Scoop on the download page | shown only while `../bucket/tabless.json` installs the latest release (`src/lib/scoop.ts`) |
| state.json example | `src/data/state-example.json`, generated — see below |
| Screens | [Desktop captures](../docs/assets/img/readme/), [manifest](src/lib/screens.ts), [image framing](src/components/Screen.astro) |
| First steps and release notes | Both pages use the same [verified release](src/lib/releases.ts). Update the examples in `src/data/i18n.ts` and the [release guides](../docs/releases/). |
| Page frame, search, nav | `src/layouts/Page.astro`, `src/scripts/site.ts` |
| Home page | `src/components/Landing.astro`, `src/scripts/landing.ts` |
| Guides, links and FAQ | `src/data/topics.ts`, `src/pages/[...guide].astro`, `src/components/Topic.astro` |
| Kanban exercise | `src/components/KanbanExample.astro`, `src/scripts/kanban.ts` |
| Canonical URLs, language pairs and structured data | `src/layouts/Page.astro`, `src/pages/sitemap.xml.ts`, `src/lib/seo.ts` |
| Download page | `src/components/Download.astro` |

## Develop

```sh
cd site
npm ci
npm run dev          # http://localhost:4321/
npm run check        # astro check (types)
npm test             # unit tests (vitest)
npm run build        # static site in dist/
npx playwright install chromium   # once
npm run test:e2e     # serves dist/ and runs Playwright on desktop + phone
```

Set `ASTRO_TELEMETRY_DISABLED=1` to stop Astro's anonymous CLI telemetry (CI does).

## Screens

Capture the running desktop app in an isolated example profile. Use a 1280 × 720
window at 200% display scale. Save the full 2560 × 1440 pixel frame directly
from Qt so that text and symbols stay sharp on high-density displays.
Keep real names, company servers, paths and credentials out of the images.
Use the same tasks and size for each palette so the comparison lines up.

- The English images live in [docs/assets/img/readme](../docs/assets/img/readme/).
  Russian versions of the site images have the same names under [ru](../docs/assets/img/readme/ru/).
- The five scenes are `today`, `calendar`, `capture`, `task` and `knowledge`.
  The README and the site open with Tabless Default (`board.png`) and Porcelain
  (`board-porcelain.png`). See [screens.ts](src/lib/screens.ts) for the other five.
- Check both languages before changing the version in the tour. Before a stable tag is
  available, the tour links to the guide on the default branch. The download page always
  follows the latest verified package list from GitHub.

After updating the two default board captures, run `node tools/social-card.mjs`
from this directory with Playwright Chromium installed. It renders the English
and Russian link previews at 2560 × 1280 using the local wordmark and fonts.

The [asset tests](tests/unit/screens.test.ts) check image pairs and dimensions.
The [browser tests](tests/e2e/site.spec.ts) change the themes and test the divider with the keyboard.

## The state.json example

Not typed by hand: `npm run state-example` cuts it from the newest release fixture in
`../tests/fixtures/state/` and brings it up to the schema the app writes (`kSchemaVersion` in
`../src/StateSerializer.h`). `tests/unit/state-example.test.ts` fails when the example lags the schema;
when the schema moves, port the new rung into `tools/state-example.mjs` and rerun it.

## Deploy

`.github/workflows/pages.yml` builds, type-checks and tests the site on every pull request that touches
`site/`, the root README, the screenshots and release guides, the state fixtures,
`src/StateSerializer.h` or `bucket/`. It deploys to GitHub Pages on pushes to `master`. It also rebuilds after the Release workflow, so the download sizes follow each release.
