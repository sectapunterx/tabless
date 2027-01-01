import { readFileSync, readdirSync, statSync } from 'node:fs';
import { BASE, REPO, SITE_ORIGIN } from '../../repo.mjs';
import { topics } from '../../src/data/topics';
import { join } from 'node:path';
import { expect, test, type Page } from '@playwright/test';

const PAGES = ['', 'ru/'].flatMap(prefix =>
  ['', 'download/', ...topics.en.map(t => t.slug + '/')].map(path => prefix + path));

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
    await expect(page.locator('h1')).toBeVisible();
    await expect(page.locator('link[rel="canonical"]')).toHaveAttribute('href', SITE_ORIGIN + '/' + path);
    await expect(page.locator('head link[hreflang]')).toHaveCount(3);
    await expect(page.locator('meta[name=robots][content*=noindex]')).toHaveCount(0);
    expect(errors).toEqual([]);
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
    expect(overflow, 'no horizontal page scroll').toBeLessThanOrEqual(0);
  });

  test(`/${path} writes the product name as Tabless`, async ({ page }) => {
    await page.goto(path);
    // Commands (scoop install tabless) and file names (tabless-v0.14.1-…) are lowercase on purpose.
    const text = await page.locator('body').evaluate((body) => {
      const copy = body.cloneNode(true) as HTMLElement;
      copy.querySelectorAll('code, pre, kbd, script, style').forEach((el) => el.remove());
      return copy.innerText ?? copy.textContent ?? '';
    });
    expect(text).not.toMatch(/(?<![\w/.-])tabless(?![\w/.-])/);
    expect(text).not.toMatch(/TABLESS(?!\.txt)/);
  });
}

test('published pages, search data and the public guide use the current product name', () => {
  const files: string[] = [];
  const walk = (dir: string) => {
    for (const f of readdirSync(dir)) {
      const p = join(dir, f);
      if (statSync(p).isDirectory()) walk(p);
      else if (/\.(html|js|json|txt|xml|css|webmanifest)$/i.test(p)) files.push(p);
    }
  };
  walk('dist');
  expect(files.filter(f => f.endsWith('.html')).length).toBeGreaterThanOrEqual(5);
  expect(files).toContain(join('dist', 'llms.txt'));
  for (const f of files) {
    const content = readFileSync(f, 'utf8');
    expect(content, f).not.toMatch(/Quiet by default|Тихо по умолчанию/i);
    expect(content, f).not.toMatch(/lowkey|\bheap\b/i);
  }
});

test('each page shares a 2× board preview in the right language', async ({ page, request }) => {
  const checked = new Set<string>();
  for (const path of PAGES) {
    await page.goto(path);
    const image = await page.locator('meta[property="og:image"]').getAttribute('content');
    const ru = path.startsWith('ru/');
    expect(image, `/${path}`).toBe(SITE_ORIGIN + (ru ? '/ru/og.png' : '/og.png'));
    await expect(page.locator('meta[property="og:image:alt"]')).toHaveAttribute('content', ru ? /канбан-доска.*по желанию/ : /Kanban board.*optional/);
    await expect(page.locator('meta[property="og:image:width"]')).toHaveAttribute('content', '2560');
    await expect(page.locator('meta[property="og:image:height"]')).toHaveAttribute('content', '1280');
    await expect(page.locator('meta[name="twitter:card"]')).toHaveAttribute('content', 'summary_large_image');
    const local = new URL(image!).pathname;
    if (checked.has(local)) continue;
    checked.add(local);
    const res = await request.get(`${BASE}${local}`);
    expect(res.status(), local).toBe(200);
    expect(res.headers()['content-type']).toContain('image/png');
    const card = await res.body();
    expect([card.readUInt32BE(16), card.readUInt32BE(20)]).toEqual([2560, 1280]);
  }
  expect(checked.size).toBe(2);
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
    const blanks = await page.$$eval('a', (links) => links.filter((link) => {
      const href = link.getAttribute('href')?.trim();
      return !href || href === '#' || !((link.getAttribute('aria-label') ?? '').trim() || link.textContent?.trim());
    }).map((link) => link.outerHTML));
    expect(blanks, path).toEqual([]);
    const hrefs = await page.$$eval('a[href]', (as) => as.map((a) => (a as HTMLAnchorElement).href));
    for (const h of hrefs) {
      const u = new URL(h);
      if (u.hostname !== 'localhost') continue;
      if (u.hash) {
        const response = await request.get(u.href.split('#')[0]);
        expect(await response.text(), h).toContain(`id="${decodeURIComponent(u.hash.slice(1))}"`);
      }
      u.hash = '';
      seen.add(u.toString());
    }
  }
  expect(seen.size).toBeGreaterThan(3);
  for (const u of seen) expect((await request.get(u)).status(), u).toBe(200);
});

test('links to pages of the old site still lead somewhere', async ({ request }) => {
  for (const [path, to] of [['demo/', `${BASE}/#try`], ['privacy/', `${BASE}/#trust`], ['docs/hotkeys/', `github.com/${REPO}/blob/master/docs/HOTKEYS.md`], ['docs/oauth-setup/', `github.com/${REPO}/blob/master/docs/OAUTH-SETUP.md`], ['changelog/', `github.com/${REPO}/releases`]]) {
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
    const card = page.locator('[data-card="Tracker permissions"]');
    await expect(card).toContainText('Tracker access starts read-only.');
    await expect(card).toContainText('For each connection, you can allow status changes, Jira field edits or comments on Jira, GitLab and GitHub. Tabless asks you to confirm each comment before sending it.');
    await expect(page.locator('#faq')).toContainText('without an account or any connected services');
    await expect(page.locator('#faq')).toContainText('If you connect a tracker, access starts read-only.');
    // the old site promised that closing a card closes the issue
    expect(await page.locator('body').innerText()).not.toMatch(/issue closes|closes the issue/i);
  });

  test('ru', async ({ page }) => {
    await page.goto('ru/');
    const card = page.locator('[data-card="Доступ к трекерам"]');
    await expect(card).toContainText('По умолчанию Tabless только читает задачи.');
    await expect(card).toContainText('В настройках подключения можно разрешить смену статуса, правку полей Jira или отправку комментариев в Jira, GitLab и GitHub. Перед отправкой каждого комментария Tabless попросит подтверждение.');
    await expect(page.locator('#faq')).toContainText('не нужны аккаунт и подключение к сервисам');
    await expect(page.locator('#faq')).toContainText('Если вы подключите трекер, по умолчанию Tabless только читает задачи.');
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
    await expect(page.locator('[data-git-bar]')).toContainText('Branch task APP-112', { timeout: 10_000 });
    await expect(page.locator('[data-git-card]')).toContainText('to do');
    await page.locator('[data-git-accept]').click();
    await expect(page.locator('[data-git-card]')).toContainText('in progress');
    await expect(page.locator('[data-git-card]')).toContainText('PR #57');
  });

  test('capture: words become chips, every completed task can be reopened', async ({ page }) => {
    await page.goto('ru/');
    const input = page.locator('.cap-in');
    await input.scrollIntoViewIfNeeded();
    await input.fill('ревью PR завтра 15:00 #api p1');
    await expect(page.locator('.chips .chip')).toHaveCount(4);
    await input.press('Enter');
    await expect(page.locator('.list .task').first()).toContainText('ревью PR');
    for (let i = 0; i < 4; i++) await page.locator('.list .task:not(.done) .tick').first().click();
    await expect(page.locator('.empty-h')).toHaveText('Все задачи выполнены.');
    await page.locator('.demo-undo').click();
    await expect(page.locator('.empty-h')).toBeHidden();
    await expect(page.locator('.list .task:not(.done)')).toHaveCount(1);
  });

  test('the preview keeps Classic and Vim explicit and confines shortcuts to the list', async ({ page }) => {
    await page.goto('');
    const task = page.locator('.list .task').first();
    const input = page.locator('.cap-in');
    await input.fill('Review login tomorrow 10:00 p1 #api');
    await page.locator('.cap button').click();
    await expect(task.locator('.tick')).toBeFocused();
    await page.keyboard.press('d');
    await expect(task).not.toHaveClass(/done/);
    await page.keyboard.press('Control+d');
    await expect(task).toHaveClass(/done/);
    await page.keyboard.press('Control+z');
    await expect(task).not.toHaveClass(/done/);
    await page.locator('.demo [data-preset]').selectOption('Vim');
    await expect(page.locator('.keys [data-preset]')).toHaveValue('Vim');
    await task.locator('.tick').focus();
    await page.keyboard.press('j');
    await page.keyboard.press('d');
    await expect(page.locator('.list .task').nth(1)).toHaveClass(/done/);
    await input.fill('tomorrow 10:00');
    await input.press('Enter');
    await expect(input).toHaveJSProperty('validationMessage', 'Give the task a title.');
    await input.fill('Keep 99:90');
    await expect(page.locator('.chips .chip')).toHaveCount(0);
    await expect(page.locator('.list .task')).toHaveCount(4);
  });

  test('Ctrl K searches the page and opens the answer', async ({ page }) => {
    await page.goto('');
    await page.waitForLoadState('networkidle');
    await page.keyboard.press('Control+k');
    const input = page.getByRole('combobox', { name: 'Search this site' });
    await expect(input).toBeFocused();
    await input.fill('obsidian');
    await expect(input).toHaveAttribute('aria-activedescendant', 'result-0');
    await page.keyboard.press('Enter');
    const answer = page.locator('#faq details', { hasText: 'Obsidian' });
    await expect(answer).toHaveAttribute('open', '');
    await expect(answer.locator('summary')).toBeFocused();
    await expect(answer).toBeInViewport();
  });

  test('"/" opens page search too', async ({ page }) => {
    await page.goto('ru/');
    await page.waitForLoadState('networkidle');
    await page.keyboard.press('/');
    await expect(page.getByRole('combobox', { name: 'Поиск по сайту' })).toBeFocused();
  });
});

test('search is reachable without a keyboard and finds text inside answers', async ({ page }) => {
  await page.goto('');
  await page.locator('.search-btn').click();
  await page.locator('.pal-in').fill('CalDAV');
  const results = page.locator('.pal-list [role="option"]');
  await results.filter({ hasText: 'invitations' }).click();
  await expect(page.locator('#faq details[open]')).toContainText('CalDAV');
  await page.locator('.search-btn').click();
  await page.locator('.pal-close').click();
  await expect(page.locator('.palette')).toBeHidden();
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

test('downloads offer a full stable set or an explicit link to the current release', async ({ page }) => {
  for (const [path, mb] of [['download/', 'MB'], ['ru/download/', 'МБ']]) {
    await page.goto(path);
    const files = page.locator('[data-files] a');
    const release = page.locator('[data-release-status]');
    await expect(release.locator('.lede a')).toHaveAttribute('href', `https://github.com/${REPO}/releases/latest`);
    await expect(release).toContainText('Apple silicon');
    await expect(release).toContainText('--no-update-check');
    await release.locator('.upgrade summary').click();
    await expect(release.locator('.upgrade a')).toBeVisible();
    await expect(release.locator('.upgrade a')).toHaveAttribute('href', `https://github.com/${REPO}/blob/master/docs/DATA.md#where-your-data-lives`);
    await expect(release.locator('.upgrade')).toContainText(path.startsWith('ru') ? 'оставьте Tabless открытым' : 'keep it open');
    if (await release.getAttribute('data-release-status') === 'unavailable') {
      await expect(files).toHaveCount(0);
      await expect(release.locator('[data-copy]')).toHaveCount(0);
      await expect(release).toContainText('Assets');
      continue;
    }
    await expect(files).toHaveCount(4);
    await expect(release.locator('a[href$="/SHA256SUMS"]')).toHaveCount(1);
    await expect(release.locator('.file-check [data-copy]')).toHaveCount(4);
    await expect(release).not.toContainText('feature-');
    for (const a of await files.all()) {
      await expect(a).toContainText(new RegExp(`\\d+\\.\\d ${mb}`));
      await expect(a).toHaveAttribute('href', new RegExp(`^https://github\\.com/${REPO}/releases/download/`));
    }
  }
});

test('theme names fit the native selectors on narrow screens', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' });
  for (const path of ['', 'ru/']) {
    await page.goto(path + '#styles');
    const controls = page.locator('.theme-picks select');
    await expect(controls.first()).toBeVisible();
    await page.evaluate(() => document.fonts.ready);
    for (const width of [320, 375, 420]) {
      await page.setViewportSize({ width, height: 740 });
      const sizes = await controls.evaluateAll(els => els.map(el => {
        const probe = el.cloneNode(true) as HTMLSelectElement;
        probe.style.cssText = 'position:fixed; visibility:hidden; width:max-content; max-width:none';
        el.after(probe);
        const natural = probe.offsetWidth;
        probe.remove();
        const box = el.getBoundingClientRect();
        return { natural, width: box.width, height: box.height, left: box.left, right: box.right, top: box.top };
      }));
      expect(sizes).toHaveLength(2);
      expect(sizes[0].top === sizes[1].top || sizes[0].left === sizes[1].left).toBe(true);
      for (const box of sizes) {
        expect(Math.round(box.width)).toBeGreaterThanOrEqual(box.natural);
        expect(box.height).toBeGreaterThanOrEqual(44);
        expect(box.left).toBeGreaterThanOrEqual(0);
        expect(box.right).toBeLessThanOrEqual(width);
      }
    }
  }
});

test('first steps link to the same release as downloads and compare actual themes in both languages', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' });
  for (const [path, title] of [['', 'What to try after installation'], ['ru/', 'Что попробовать после установки']]) {
    const errors = collectErrors(page);
    await page.goto(path + 'download/');
    const release = page.locator('[data-release-status]');
    const complete = await release.getAttribute('data-release-status') === 'complete';
    const notes = await release.locator(complete ? '.files-note a[href*="/releases/tag/"]' : '.lede a').getAttribute('href');
    expect(notes).toBeTruthy();
    await page.goto(path);
    await expect(page.locator('.hero #changes')).toHaveCount(0);
    await page.locator('#get #changes summary').click();
    await expect(page.locator('#changes summary')).toHaveText(title);
    await expect(page.locator('#changes code').first()).toHaveText('has:draft');
    await expect(page.locator('#changes .notes-link')).toHaveAttribute('href', notes!);
    if (complete) await expect(page.locator('#changes .notes-link')).toContainText(notes!.split('/').pop()!);
    else await expect(page.locator('#changes')).not.toContainText(/v\d+\.\d+\.\d+|Alt/);
    await page.locator('#changes a[href="#styles"]').click();
    const [left, right] = [page.locator('[data-theme-side="0"]'), page.locator('[data-theme-side="1"]')];
    const slider = page.locator('.compare [role="slider"]');
    await expect(left).toHaveValue('board');
    await expect(right).toHaveValue('board-porcelain');
    await expect(slider).toHaveAttribute('aria-valuetext', 'Tabless Default 50%, Porcelain 50%');
    await slider.press('Home');
    await expect(slider).toHaveAttribute('aria-valuenow', '0');
    await left.selectOption({ label: 'Porcelain' });
    await expect(right).toHaveValue('board');
    await expect(slider).toHaveAttribute('aria-valuetext', 'Porcelain 50%, Tabless Default 50%');
    await slider.press('ArrowRight');
    await expect(slider).toHaveAttribute('aria-valuenow', '52');
    await slider.press('End');
    await expect(slider).toHaveAttribute('aria-valuenow', '100');
    const selected = new Set<string>();
    const frame = page.locator('.compare-right');
    for (const title of ['Aurora', 'Linen', 'Tabless Default', 'Ember', 'Deepwater', 'Orchid', 'Porcelain']) {
      await right.selectOption({ label: title });
      await expect(frame).toHaveAttribute('alt', new RegExp(title + '$'));
      await frame.scrollIntoViewIfNeeded();
      selected.add(await frame.evaluate(async (el: HTMLImageElement) => {
        await el.decode();
        if (el.naturalWidth !== 2560 || el.naturalHeight !== 1440) throw new Error('Bad desktop capture');
        return el.currentSrc;
      }));
      await expect(slider).toHaveAttribute('aria-valuenow', '50');
    }
    expect(selected.size).toBe(7);
    await page.locator('#changes summary').click();
    await expect(page.locator('#changes')).toHaveJSProperty('open', false);
    await page.goto(path + '#changes');
    await expect(page.locator('#changes')).toHaveJSProperty('open', true);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
    expect(errors).toEqual([]);
  }
});
