import { readFileSync, readdirSync, statSync } from 'node:fs';
import { BASE, REPO } from '../../repo.mjs';
import { join } from 'node:path';
import { expect, test, type Page } from '@playwright/test';

const PAGES = ['', 'ru/', 'download/', 'ru/download/', 'offline-kanban-board/', 'ru/offline-kanban-board/', 'offline-task-manager/', 'ru/offline-task-manager/'];

function collectErrors(page: Page): string[] {
  const errors: string[] = [];
  page.on('pageerror', (e) => errors.push(`pageerror: ${e.message}`));
  page.on('console', (m) => m.type() === 'error' && errors.push(`console: ${m.text()}`));
  page.on('requestfailed', (r) => errors.push(`requestfailed: ${r.url()}`));
  page.on('request', (r) => {
    const u = new URL(r.url());
    if (u.hostname !== 'localhost') errors.push(`third-party request: ${r.url()}`);
  });
  return errors;
}

for (const path of PAGES) {
  test(`/${path} renders cleanly`, async ({ page }) => {
    const errors = collectErrors(page);
    const res = await page.goto(path);
    expect(res?.status()).toBe(200);
    await page.waitForLoadState('networkidle');
    await expect(page.locator('h1').first()).toBeVisible();
    expect(errors).toEqual([]);
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
    expect(overflow, 'no horizontal page scroll').toBeLessThanOrEqual(0);
  });

  test(`/${path} writes the product name as Tabless`, async ({ page }) => {
    await page.goto(path);
    // Commands (scoop install tabless) and file names (tabless-v0.9.0-…) are lowercase on purpose.
    const text = await page.locator('body').evaluate((body) => {
      const copy = body.cloneNode(true) as HTMLElement;
      copy.querySelectorAll('code, pre, kbd, script, style').forEach((el) => el.remove());
      return copy.innerText ?? copy.textContent ?? '';
    });
    expect(text).not.toMatch(/(?<![\w/.-])tabless(?![\w/.-])/);
    expect(text).not.toMatch(/TABLESS(?!\.txt)/);
  });
}

test('the old names appear only where the page explains the move', () => {
  const files: string[] = [];
  const walk = (dir: string) => {
    for (const f of readdirSync(dir)) {
      const p = join(dir, f);
      if (statSync(p).isDirectory()) walk(p);
      else if (p.endsWith('.html')) files.push(p);
    }
  };
  walk('dist');
  expect(files.length).toBeGreaterThanOrEqual(5);
  // The tagline is gone from the site, and no page writes an old name in capitals. lowkey-* file names
  // and lowkey/lowkey, heap/heap paths stay: releases before the rename and the migration note need them.
  for (const f of files) {
    const html = readFileSync(f, 'utf8');
    expect(html, f).not.toMatch(/Quiet by default|Тихо по умолчанию/i);
    expect(html, f).not.toMatch(/Lowkey|LOWKEY|MOVED-TO-LOWKEY/);
  }
});

test('every page has a social card picture that loads', async ({ page, request }) => {
  for (const path of PAGES) {
    await page.goto(path);
    const image = await page.locator('meta[property="og:image"]').getAttribute('content');
    expect(image, `/${path}`).toMatch(/^https:\/\/[^/]+\/og\.png$/);
    await expect(page.locator('meta[name="twitter:card"]')).toHaveAttribute('content', 'summary_large_image');
    const local = new URL(image!).pathname;
    const res = await request.get(`${BASE}${local}`);
    expect(res.status(), local).toBe(200);
    expect(res.headers()['content-type']).toContain('image/png');
  }
});

test('unknown pages get the 404 page', async ({ page }) => {
  const res = await page.goto('does-not-exist/');
  expect(res?.status()).toBe(404);
  await expect(page.getByRole('heading', { name: 'This page is not here.' })).toBeVisible();
});

test('internal links all resolve', async ({ page, request }) => {
  const seen = new Set<string>();
  for (const path of PAGES) {
    await page.goto(path);
    const hrefs = await page.$$eval('a[href]', (as) => as.map((a) => (a as HTMLAnchorElement).href));
    for (const h of hrefs) {
      const u = new URL(h);
      if (u.hostname !== 'localhost') continue;
      u.hash = '';
      seen.add(u.toString());
    }
  }
  expect(seen.size).toBeGreaterThan(3);
  for (const u of seen) expect((await request.get(u)).status(), u).toBe(200);
});

test('links to pages of the old site still lead somewhere', async ({ request }) => {
  for (const [path, to] of [['demo/', `${BASE}/#try`], ['privacy/', `${BASE}/#trust`], ['docs/hotkeys/', `github.com/${REPO}/tree/master/docs`], ['changelog/', `github.com/${REPO}/releases`]]) {
    const res = await request.get(path);
    expect(res.status(), path).toBe(200);
    expect(await res.text(), path).toContain(`url=${to.startsWith('/') ? to : 'https://' + to}`);
  }
});

test('the language switch leads to the same page in the other language', async ({ page }) => {
  await page.goto('download/');
  await page.locator('header .lang-switch').click();
  await expect(page).toHaveURL(new RegExp(`${BASE}/ru/download/$`));
  await expect(page.locator('html')).toHaveAttribute('lang', 'ru');
  await page.locator('header .lang-switch').click();
  await expect(page).toHaveURL(new RegExp(`${BASE}/download/$`));
});

test.describe('tracker writes are described as off by default', () => {
  test('en', async ({ page }) => {
    await page.goto('');
    const card = page.locator('[data-card="Read-only until you turn it on"]');
    await expect(card).toContainText('Tracker access starts read-only.');
    await expect(card).toContainText('You can separately allow status changes, Jira field edits and comments on Jira, GitLab or GitHub. Each comment requires confirmation on the ticket.');
    await expect(page.locator('#faq')).toContainText('by default nothing is written back');
    // the old site promised that closing a card closes the issue
    expect(await page.locator('body').innerText()).not.toMatch(/issue closes|closes the issue/i);
  });

  test('ru', async ({ page }) => {
    await page.goto('ru/');
    const card = page.locator('[data-card="Только чтение, пока не включите"]');
    await expect(card).toContainText('По умолчанию Tabless только читает задачи.');
    await expect(card).toContainText('Для каждого трекера можно отдельно разрешить смену статуса, редактирование полей Jira и публикацию комментариев в Jira, GitLab или GitHub. Каждый комментарий нужно подтвердить в тикете.');
    await expect(page.locator('#faq')).toContainText('обратно по умолчанию ничего не пишется');
  });
});

test('the state.json example is the current schema', async ({ page }) => {
  await page.goto('');
  const example = page.locator('[data-state-example]');
  await expect(example.locator('figcaption')).toContainText('schema 12');
  const code = await example.locator('pre').innerText();
  expect(code).toContain('"scheduledAt"');
  expect(code).not.toMatch(/"deadline"|"schemaVersion": 5/);
});

test('the copy keeps at most the allowed emotional lines', async ({ page }) => {
  for (const path of ['', 'ru/']) {
    await page.goto(path);
    const text = await page.locator('body').innerText();
    expect(text).not.toMatch(/не обидимся|won.t be offended|Попробуйте один день/i);
  }
});

test.describe('home page scenes', () => {
  test.skip(({ isMobile }) => isMobile, 'keyboard and pointer checks are desktop checks');

  test('the git button plays the scene again after it ran on scroll', async ({ page }) => {
    await page.goto('');
    await page.locator('[data-git]').scrollIntoViewIfNeeded();
    const out = page.locator('[data-git-out]');
    await expect(out).toBeVisible({ timeout: 10_000 });
    await page.locator('[data-git-run]').click();
    await expect(out).toBeHidden();
    await expect(page.locator('[data-git-head]')).toHaveText('main');
    await expect(out).toBeVisible({ timeout: 10_000 });
    await expect(page.locator('[data-git-bar]')).toContainText('APP-112');
  });

  test('the git scene names the branch’s task', async ({ page }) => {
    await page.goto('');
    await page.locator('[data-git-run]').scrollIntoViewIfNeeded();
    await page.locator('[data-git-run]').click();
    await expect(page.locator('[data-git-bar]')).toContainText('Working on APP-112', { timeout: 10_000 });
    await expect(page.locator('[data-git-card]')).toContainText('in progress');
    await expect(page.locator('[data-git-card]')).toContainText('PR #57');
  });

  test('capture: words become chips, d closes, the empty state shows', async ({ page }) => {
    await page.goto('ru/');
    const input = page.locator('.cap-in');
    await input.scrollIntoViewIfNeeded();
    await input.fill('ревью PR завтра 15:00 #api p1');
    await expect(page.locator('.chips .chip')).toHaveCount(4);
    await input.press('Enter');
    await expect(page.locator('.list .task').first()).toContainText('ревью PR');
    for (let i = 0; i < 4; i++) await page.locator('.list .task:not(.done) .tick').first().click();
    await expect(page.locator('.empty-h')).toHaveText('Пусто. Всё сделано.');
  });

  test('Ctrl K searches the page and opens the answer', async ({ page }) => {
    await page.goto('');
    await page.waitForLoadState('networkidle');
    await page.keyboard.press('Control+k');
    const input = page.getByRole('combobox', { name: 'Search this site' });
    await expect(input).toBeFocused();
    await input.fill('obsidian');
    await page.keyboard.press('Enter');
    await expect(page.locator('#faq details', { hasText: 'Obsidian' })).toHaveAttribute('open', '');
  });

  test('"/" opens the search too, as the filter key does in the app', async ({ page }) => {
    await page.goto('ru/');
    await page.waitForLoadState('networkidle');
    await page.keyboard.press('/');
    await expect(page.getByRole('combobox', { name: 'Поиск по сайту' })).toBeFocused();
  });
});

test('the download buttons name this platform and lead to the download page', async ({ page, isMobile }) => {
  await page.goto('');
  await page.waitForLoadState('networkidle');
  const cta = page.locator('.hero a[data-os-cta]');
  if (isMobile) {
    await expect(cta).toHaveText('Download Tabless');
    await page.goto('download/');
    await expect(page.locator('[data-mobile-note]')).toBeVisible();
  } else {
    await expect(cta).toHaveText(/Download for (Linux|Windows|macOS)/);
    await expect(cta).toHaveAttribute('href', `${BASE}/download/`);
    await cta.click();
    await expect(page).toHaveURL(new RegExp(`${BASE}/download/$`));
    await expect(page.locator('.os-col.mine')).toHaveCount(1);
  }
});

test('the header links to GitHub and the footer to GitHub and the releases', async ({ page, isMobile }) => {
  for (const [path, releases] of [['', 'Releases'], ['ru/', 'Релизы']]) {
    await page.goto(path);
    const gh = page.locator('.nav .gh-link');
    await expect(gh).toHaveAttribute('href', `https://github.com/${REPO}`);
    if (isMobile) await expect(gh).toBeHidden();
    else await expect(gh).toBeVisible();
    const foot = page.locator('.foot-links');
    await expect(foot.getByRole('link', { name: 'GitHub' })).toHaveAttribute('href', `https://github.com/${REPO}`);
    await expect(foot.getByRole('link', { name: releases })).toHaveAttribute('href', `https://github.com/${REPO}/releases`);
  }
});

test('the download page lists every file with its size', async ({ page }) => {
  for (const [path, mb] of [['download/', 'MB'], ['ru/download/', 'МБ']]) {
    await page.goto(path);
    const files = page.locator('[data-files] a');
    await expect(files).toHaveCount(4);
    for (const a of await files.all()) {
      await expect(a).toContainText(new RegExp(`\\d+\\.\\d ${mb}`));
      await expect(a).toHaveAttribute('href', new RegExp(`^https://github\\.com/${REPO}/releases/download/`));
    }
  }
});
