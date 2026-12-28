# Tabless website

The [Tabless website](https://tabless.dev/) has English and Russian home pages,
downloads, offline kanban and task manager guides, plus a shared 404 page.
[Redirects](astro.config.mjs) keep earlier links to features and individual manuals useful.

Check changes to public claims against the [verification guide](PROMISES.md).
Keep both languages, [llms.txt](public/llms.txt) and the [main README](../README.md) consistent.

## Stack

- **Astro 7**, static output. **GSAP** (ScrollTrigger) and **Lenis** for the scroll scenes; both respect
  `prefers-reduced-motion`.
- Fonts are self-hosted via `@fontsource` (Golos Text, JetBrains Mono). The site makes no third-party
  requests, runs no analytics and sets no cookies — an e2e test fails if a page requests another host.
- The home page uses illustrative examples in declarative shadow roots. The capture list is
  an interactive preview in memory. The Git scene simulates an optional status change.
  Neither connects to a real account.

## Where things are

| What | Where |
|---|---|
| All copy, ru + en | `src/data/i18n.ts` (runtime strings of the capture demo: `src/scripts/landing.ts`) |
| The repository name (download links, releases API, source links) | `REPO` in `src/lib/site.ts`; the Pages path is `base` in `astro.config.mjs` |
| Download files and sizes | GitHub’s latest stable release at build time (`src/lib/github.ts`), falling back to the official release page if its file list is incomplete or unavailable |
| Scoop on the download page | shown only while `../bucket/tabless.json` installs the latest release (`src/lib/scoop.ts`) |
| state.json example | `src/data/state-example.json`, generated — see below |
| Screens | `src/screens/<name>.html` (ru) and `<name>.en.html` (generated) |
| Page frame, search, nav | `src/layouts/Page.astro`, `src/scripts/site.ts` |
| Home page | `src/components/Landing.astro`, `src/scripts/landing.ts` |
| Offline guides | `src/components/Topic.astro`, `src/data/topics.ts` |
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

After the mockups change, re-extract the fragments (Playwright's Chromium renders the `.dc.html` sheets):

```sh
MOCKUPS="/path/to/screens" node tools/extract-screens.mjs H2-Board H2-Today H2-Calendar H2-Task H2-Knowledge Q-Board
```

`X-Capture.html` was made from `X-Oth-Capture` by hand (sheet title and frame removed, windows moved into
the frame) — repeat that when re-extracting it.

English screens are generated from the Russian ones with the dictionary `tools/screens.en.json`:

```sh
node tools/screen-strings.mjs strings.json   # every Russian string, with the translations known so far
npm run screens:en                           # fails on any string without a translation
```

`tests/unit/screens.test.ts` fails when a screen has a string without a translation, or when the committed
`.en.html` files are not what the translator makes now.

## The state.json example

Not typed by hand: `npm run state-example` cuts it from the newest release fixture in
`../tests/fixtures/state/` and brings it up to the schema the app writes (`kSchemaVersion` in
`../src/StateSerializer.h`). `tests/unit/state-example.test.ts` fails when the example lags the schema;
when the schema moves, port the new rung into `tools/state-example.mjs` and rerun it.

## Deploy

`.github/workflows/pages.yml` builds, type-checks and tests the site on every pull request that touches
`site/`, the state fixtures, `src/StateSerializer.h` or `bucket/`, and deploys to GitHub Pages on pushes to
`master`. It also rebuilds after the Release workflow, so the download sizes follow each release.
