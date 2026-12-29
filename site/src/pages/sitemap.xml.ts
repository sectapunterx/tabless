import type { APIRoute } from 'astro';
import { topics } from '../data/topics';
import { languages, localizedUrls } from '../lib/seo';

export const GET: APIRoute = ({ site }) => {
  const paths = ['', 'download/', ...topics.en.map((t) => t.slug + '/')];
  const entries = paths.flatMap((path) => {
    const links = localizedUrls(path, site!);
    const alt = Object.entries(links)
      .map(([lang, href]) => `    <xhtml:link rel="alternate" hreflang="${lang}" href="${href}"/>`)
      .join('\n');
    return languages.map((lang) => `  <url>\n    <loc>${links[lang]}</loc>\n${alt}\n  </url>`);
  });
  const xml = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">
${entries.join('\n')}
</urlset>
`;
  return new Response(xml, { headers: { 'Content-Type': 'application/xml; charset=utf-8' } });
};
