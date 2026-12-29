// @ts-check
import { defineConfig } from 'astro/config';
import { GITHUB_URL } from './src/lib/site.ts';
import { BASE, SITE_ORIGIN } from './repo.mjs';

// Served from GitHub Pages on its own domain, at the root (repo.mjs, public/CNAME).
const base = BASE;
const repo = GITHUB_URL;

// Keep links to previous pages useful, including individual manuals.
const docs = ['tutorial', 'hotkeys', 'integrations', 'oauth-setup', 'data', 'distribution', 'packaging'];
const areas = { plan: 'day', time: 'day', know: 'day', connect: 'trust', flow: 'keys' };
const redirects = {
  '/demo': `${base}/#try`,
  '/privacy': `${base}/#trust`,
  '/compare': `${base}/`,
  '/features': `${base}/`,
  ...Object.fromEntries(Object.entries(areas).map(([name, id]) => [`/features/${name}`, `${base}/#${id}`])),
  '/docs': `${repo}/tree/master/docs`,
  ...Object.fromEntries(docs.map((d) => [`/docs/${d}`, `${repo}/blob/master/docs/${d.toUpperCase()}.md`])),
  '/changelog': `${repo}/releases`,
  '/brand': `${base}/`,
};

export default defineConfig({
  site: SITE_ORIGIN,
  base: base || '/',
  trailingSlash: 'always',
  devToolbar: { enabled: false },
  redirects,
});
