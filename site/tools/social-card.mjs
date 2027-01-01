// Run from site/ after refreshing the desktop captures. This uses the same
// Playwright browser, QHD screenshots and local fonts as the rest of the site.
import { readFile, mkdir } from 'node:fs/promises';
import { join } from 'node:path';
import { chromium } from '@playwright/test';

const wordmark = await readFile('src/assets/tabless-wordmark.svg', 'utf8');
const dataUrl = async (path, mime) => `data:${mime};base64,${(await readFile(path)).toString('base64')}`;
const fonts = [];
for (const weight of [400, 600]) {
  for (const script of ['latin', 'cyrillic']) {
    const path = `node_modules/@fontsource/golos-text/files/golos-text-${script}-${weight}-normal.woff2`;
    const src = await dataUrl(path, 'font/woff2');
    const range = script === 'latin' ? 'U+0000-024F,U+2000-206F' : 'U+0400-052F';
    fonts.push(`@font-face { font-family: Golos; font-weight: ${weight}; src: url(${src}); unicode-range: ${range} }`);
  }
}

const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: 1280, height: 640 }, deviceScaleFactor: 2, offline: true });
  for (const [locale, heading, text] of [
    ['', 'Offline Kanban for developers.', 'Personal tasks and notes, with optional Jira, GitLab and GitHub connections.'],
    ['ru', 'Канбан-доска для разработчика.', 'План и заметки доступны офлайн. Jira, GitLab и GitHub можно подключить по желанию.'],
  ]) {
    const board = await dataUrl(join('../docs/assets/img/readme', locale, 'board.png'), 'image/png');
    await page.setContent(`<!doctype html><html lang="${locale || 'en'}"><style>
      ${fonts.join('\n')}
      body { margin: 0; background: #0c0e11; color: #e9edf2; font-family: Golos; overflow: hidden; }
      main { height: 640px; margin-left: 68px; display: flex; flex-direction: column; justify-content: center; }
      svg { width: 356px; }
      h1 { width: 400px; font-size: 40px; line-height: 1.1; text-wrap: balance; letter-spacing: -.035em; margin: 50px 0 0; font-weight: 600; }
      p { font-size: 25px; letter-spacing: -.015em; line-height: 1.4; color: #b7bfcc; width: 396px; margin: 22px 0 0; text-wrap: balance; }
      img { position: absolute; left: 532px; top: 76px; width: 1170px; border: 1px solid #353842;
            border-radius: 20px; box-shadow: 0 24px 66px #0007; }
    </style>
    <main>${wordmark}<h1>${heading}</h1><p>${text}</p></main>
    <img alt="Tabless" src="${board}"></html>`);
    await page.evaluate(async () => { await document.fonts.ready; await document.images[0].decode(); });
    const dir = join('public', locale);
    await mkdir(dir, { recursive: true });
    await page.screenshot({ path: join(dir, 'og.png') });
  }
} finally {
  await browser.close();
}
