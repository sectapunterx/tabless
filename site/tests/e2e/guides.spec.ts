import { expect, test } from '@playwright/test';
import { readFileSync } from 'node:fs';
import { SITE_ORIGIN } from '../../repo.mjs';
import { topics } from '../../src/data/topics';

const root = SITE_ORIGIN + '/';
const paths = ['', 'download/', ...topics.en.map(t => t.slug + '/')];
const pages = paths.flatMap(path => [path, 'ru/' + path]);

test('the sitemap contains exactly the localized guides, download pages and home pages', async ({ request, page }) => {
  const robots = await (await request.get('robots.txt')).text();
  expect(robots).toContain('Sitemap: ' + root + 'sitemap.xml');
  const xml = await (await request.get('sitemap.xml')).text();
  const links = await page.evaluate((source) => {
    const doc = new DOMParser().parseFromString(source, 'application/xml');
    return Array.from(doc.getElementsByTagNameNS('*', 'url'), entry => ({
      url: entry.getElementsByTagNameNS('*', 'loc')[0].textContent,
      links: Array.from(entry.getElementsByTagNameNS('http://www.w3.org/1999/xhtml', 'link'),
        a => [a.getAttribute('hreflang'), a.getAttribute('href')]),
    }));
  }, xml);
  expect(links.map(l => l.url).sort()).toEqual(pages.map(p => root + p).sort());
  expect(new Set(links.map(l => l.url)).size).toBe(pages.length);
  for (const { url, links: alt } of links) {
    const path = url!.slice(root.length).replace(/^ru\//, '');
    expect(alt).toEqual([['en', root + path], ['ru', root + 'ru/' + path], ['x-default', root + path]]);
  }
});

test.describe('every guide works without scripts', () => {
  test.use({ javaScriptEnabled: false });
  test('visible text, links and structured data describe the page in its own language', async ({ page }) => {
    const titles = new Set<string>();
    const descriptions = new Set<string>();
    for (const path of pages) {
      const ru = path.startsWith('ru/');
      const slug = path.replace(/^ru\//, '');
      const res = await page.goto(path, { waitUntil: 'domcontentloaded' });
      expect(res?.status(), path).toBe(200);
      const lang = ru ? 'ru' : 'en';
      await expect(page.locator('html')).toHaveAttribute('lang', lang);
      await expect(page.locator('h1')).toBeVisible();
      const title = await page.title();
      const description = await page.locator('meta[name=description]').getAttribute('content');
      expect(title, path).toContain('Tabless');
      expect(description?.length).toBeGreaterThan(45);
      titles.add(title);
      descriptions.add(description!);
      for (const [code, prefix] of [['ru', 'ru/'], ['en', ''], ['x-default', '']]) {
        await expect(page.locator('head link[hreflang="' + code + '"]')).toHaveAttribute('href', root + prefix + slug);
      }
      const blocks = (await page.locator('script[type="application/ld+json"]').allTextContents()).map(s => JSON.parse(s));
      expect(blocks.every(b => b['@context'] === 'https://schema.org')).toBe(true);
      const types = blocks.map(b => b['@type']);
      if (!slug) {
        expect(types).toContain('SoftwareApplication');
        if (!ru) expect(types).toContain('WebSite');
        await expect(page.locator('.hero .sub a')).toHaveAttribute('href', '/' + (ru ? 'ru/' : '') + 'offline-kanban-board/');
        await expect(page.locator('#guides a')).toHaveCount(topics[lang].length);
        await expect(page.locator('section#guides')).toHaveAttribute('data-name', ru ? 'Примеры' : 'Guides');
        await expect(page.locator('.hero h1')).toHaveText(ru ? 'Канбан-доска для разработчика.' : 'Offline Kanban for developers.');
        const tech = page.locator('.hero-copy > .facts:first-child');
        await expect(tech).toHaveText(ru ? 'C++20 · Qt 6 · Без Electron' : 'C++20 · Qt 6 · No Electron');
        await expect(tech).toBeInViewport({ ratio: 1 });
        expect(await tech.evaluate(el => parseFloat(getComputedStyle(el).fontSize))).toBeGreaterThanOrEqual(15);
        const local = page.locator('.hero .sub strong');
        await expect(local).toBeVisible();
        await expect(local).toHaveText(ru ? 'Можно работать без аккаунта и без трекера.' : 'No account or tracker required.');
        expect(await local.evaluate(el => Number(getComputedStyle(el).fontWeight))).toBeGreaterThanOrEqual(600);
        await expect(page.locator('.hero')).not.toContainText(/read.only|только для чтения|токены|tokens|Jira/i);
        await expect(page.locator('#trust')).toContainText(ru ? 'хранилище учётных данных ОС' : 'OS credential store');
        await expect(page.locator('.hero .privacy a')).toHaveAttribute('href', '#connections');
        await expect(page.locator('#connections code')).toHaveText('--no-update-check');
        await expect(page.locator('#connections a').first()).toHaveAttribute('href', /DATA\.md#check-network-access$/);
        await expect(page.locator('#connections a').last()).toHaveAttribute('href', /INTEGRATIONS\.md#where-secrets-live$/);
      } else {
        const crumb = blocks.find(b => b['@type'] === 'BreadcrumbList');
        expect(crumb.itemListElement[1].item).toBe(root + path);
        expect(crumb.itemListElement[1].name).toBe(await page.locator('.crumbs [aria-current]').textContent());
        expect(types).not.toContain('SoftwareApplication');
        if (slug !== 'download/') {
          const faq = blocks.find(b => b['@type'] === 'FAQPage');
          expect(faq.mainEntity.map((q: {name: string}) => q.name)).toEqual(await page.locator('.topic summary').allTextContents());
          expect(faq.mainEntity.map((q: {acceptedAnswer: {text: string}}) => q.acceptedAnswer.text)).toEqual(await page.locator('.topic details p').allTextContents());
          await expect(page.locator('.topic-shot img')).toHaveAttribute('width', '2560');
          await expect(page.locator('.topic-shot img')).toHaveAttribute('height', '1440');
        }
      }
      if (slug.includes('kanban')) {
        await expect(page.locator('[data-card-id]')).toHaveCount(3);
        await expect(page.locator('[data-advance]').first()).toBeHidden();
      }
    }
    expect(titles.size).toBe(pages.length);
    expect(descriptions.size).toBe(pages.length);
    await page.goto('404.html');
    await expect(page.locator('meta[name=robots]')).toHaveAttribute('content', 'noindex');
    await expect(page.locator('link[rel=canonical], head link[hreflang], script[type="application/ld+json"]')).toHaveCount(0);
  });
});

test('readers can follow the offline guide to their next step and get the app', async ({ page }) => {
  for (const prefix of ['', 'ru/']) {
    await page.goto(prefix + 'offline-task-manager/');
    const path = '/' + prefix + 'resume-a-task/';
    await page.locator('.related a[href="' + path + '"]').click();
    await expect(page).toHaveURL(new RegExp(path + '$'));
    const cards = page.locator('.topic .trio .tcard');
    await expect(cards).toHaveCount(3);
    await expect(cards.nth(1)).toContainText(prefix ? 'Мои шаги' : 'My steps');
    const next = prefix ? 'Повторить запрос с тем же ключом' : 'Retry with the same key';
    await expect(cards.nth(1)).toContainText(next);
    await expect(cards.last()).toContainText(next);
    const help = page.locator('.topic-faq details').first();
    await help.locator('summary').press('Enter');
    await expect(help.locator('p')).toBeVisible();
    await page.evaluate(() => document.fonts.ready);
    for (const width of [320, 375, 560, 768]) {
      await page.setViewportSize({ width, height: 720 });
      const overflow = await cards.evaluateAll(items => Math.max(...items.map(el => el.scrollWidth - el.clientWidth)));
      expect(overflow).toBeLessThanOrEqual(1);
    }
    await page.locator('.topic .cta a.dl').last().click();
    await expect(page).toHaveURL(new RegExp('/' + prefix + 'download/$'));
  }
});

test('older links to guide screenshots still serve the current captures', async ({request}) => {
  for (const name of ['board', 'today']) {
    const res = await request.get('img/' + name + '.png');
    const actual = await res.body();
    expect(actual.equals(readFileSync('../docs/assets/img/readme/' + name + '.png'))).toBe(true);
  }
});

for (const lang of ['', 'ru/']) {
  test(lang + 'Kanban board supports a keyboard, buttons, dragging and offline use after loading', async ({ context, page, isMobile }) => {
    await page.goto(lang + 'offline-kanban-board/');
    const start = page.locator('[data-card-id="0"]');
    const doing = page.locator('[data-lane="1"]');
    const advance = start.locator('[data-advance]');
    const lab = page.locator('[data-lab]');
    await expect(advance).toBeVisible();
    await context.setOffline(true);
    try {
      await page.locator('a[href="#example"]').click();
      if (isMobile) await advance.tap();
      else await start.dragTo(doing.locator('h3'));
      await expect(doing.locator('[data-count]')).toHaveText('2');
      await expect(lab).toHaveClass(/over/);
      await expect(advance).toBeFocused();
      await start.locator('[data-back]').click();
      await expect(doing.locator('[data-count]')).toHaveText('1');
      await lab.locator('[data-undo]').click();
      await expect(lab).toHaveClass(/over/);
      await advance.press('ArrowRight');
      await expect(page.locator('[data-lane="2"] [data-card-id="0"]')).toBeVisible();
      await advance.press('Control+z');
      await expect(doing.locator('[data-count]')).toHaveText('2');
      await expect(advance).toBeFocused();
      await page.keyboard.press('Control+z');
      await expect(doing.locator('[data-count]')).toHaveText('1');
      await expect(advance).toBeFocused();
      await page.keyboard.press('ArrowRight');
      await expect(doing.locator('[data-count]')).toHaveText('2');
      await lab.locator('[data-reset]').click();
      await expect(lab.locator('[data-count]')).toHaveText(['1', '1', '1']);
      await expect(lab.locator('[data-reset]')).toBeDisabled();
    } finally { await context.setOffline(false); }
    await page.reload();
    await expect(lab.locator('[data-undo]')).toBeDisabled();
    await expect(lab.locator('[data-count]')).toHaveText(['1', '1', '1']);
  });

  test(lang + 'guide search from another page and a first terminal command', async ({ page }) => {
    await page.goto(lang + 'download/');
    await page.locator('.search-btn').click();
    const search = page.locator('.pal-in');
    await search.fill(lang ? 'оффлайн доска' : 'offline kanban board');
    await expect(page.locator('.pal-list [aria-selected=true]')).toContainText(/канбан|kanban/i);
    await search.press('Enter');
    await expect(page).toHaveURL(new RegExp('/' + lang + 'offline-kanban-board/$'));
    await page.locator('.search-btn').click();
    await search.fill(lang ? 'лог из терминала' : 'terminal output');
    await search.press('Enter');
    await expect(page).toHaveURL(new RegExp('/' + lang + 'terminal-logs/$'));
    const cmd = page.locator('.commands figure').first();
    await expect(cmd.locator('code')).toContainText('tabless note --stdin');
    await page.evaluate(() => {
      Object.defineProperty(navigator, 'clipboard', { configurable: true, value: undefined });
    });
    await cmd.locator('button').click();
    expect(await page.evaluate(() => window.getSelection()?.toString())).toBe(await cmd.locator('code').textContent());
  });
}
