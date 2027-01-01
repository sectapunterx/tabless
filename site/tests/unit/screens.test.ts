import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { palettes, screenshot, type ScreenName } from '../../src/lib/screens';
import { copy } from '../../src/data/i18n';

const capture = (name: string) => new URL('../../../docs/assets/img/readme/' + name + '.png', import.meta.url);

describe('captured desktop screens', () => {
  it('ships every scene and palette in both languages at native 2× density', () => {
    expect(palettes.map(([, title]) => title).sort()).toEqual([
      'Aurora', 'Deepwater', 'Ember', 'Linen', 'Orchid', 'Porcelain', 'Tabless Default',
    ]);
    const scenes: ScreenName[] = ['today', 'calendar', 'capture', 'task', 'knowledge', ...palettes.map(([file]) => file)];
    for (const name of scenes) {
      expect(screenshot('ru', name)).not.toBe(screenshot('en', name));
      const en = readFileSync(capture(name));
      const ru = readFileSync(capture('ru/' + name));
      expect(en.equals(ru), name).toBe(false);
      for (const img of [en, ru]) {
        expect(img.subarray(0, 8).toString('hex')).toBe('89504e470d0a1a0a');
        expect([img.readUInt32BE(16), img.readUInt32BE(20)]).toEqual([2560, 1440]);
      }
    }
  });

  it('keeps the light and dark README boards and its extra images in sync', () => {
    const readme = readFileSync(new URL('../../../README.md', import.meta.url), 'utf8');
    expect(palettes.slice(0, 2)).toEqual([['board', 'Tabless Default'], ['board-porcelain', 'Porcelain']]);
    expect(readme).toContain('**Tabless Default**');
    expect(readme).toContain('**Porcelain**');
    const lead = readme.split('docs/assets/img/readme/from-issue-to-plan.gif')[0];
    expect(lead).toContain('<b>No account or tracker required.</b>');
    expect(lead).toContain('<strong>Native C++20 · Qt 6 · No Electron</strong>');
    expect(lead).not.toMatch(/read.only|credential store|tokens|Jira/i);
    expect(readme).toMatch(/## Optional integrations[\s\S]*read-only/);
    expect(readme).toContain('docs/INTEGRATIONS.md#where-secrets-live');
    expect(readme).toContain('docs/DATA.md#check-network-access');
    expect(readme).toContain('prefers-reduced-motion: reduce');
    for (const name of ['board', 'board-porcelain', 'quiet', 'command']) {
      expect(readme).toContain(`docs/assets/img/readme/${name}.png`);
      const img = readFileSync(capture(name));
      expect([img.readUInt32BE(16), img.readUInt32BE(20)]).toEqual([2560, 1440]);
    }
    expect(readme).toContain('https://tabless.dev/download/');
    expect(readme).toContain('/releases/latest');
    expect(readme).not.toMatch(/#whats-new|docs\/releases\/v\d|\bv?\d+\.\d+\.\d+\b/i);
  });

  it('has a bilingual release guide for the desktop build and localized first steps', () => {
    const build = readFileSync(new URL('../../../CMakeLists.txt', import.meta.url), 'utf8');
    const version = build.match(/project\(\w+ VERSION (\d+\.\d+\.\d+)/)?.[1];
    expect(version).toBeDefined();
    const notes = readFileSync(new URL(`../../../docs/releases/v${version}.md`, import.meta.url), 'utf8');
    expect(notes).toMatch(/^##? [A-Za-z]/m);
    expect(notes).toMatch(/[А-Яа-я]/);
    expect(copy.ru.changes.dependencies).toContain('Зависит от');
    expect(copy.en.changes.dependencies).toContain('Depends on');
    for (const t of Object.values(copy)) {
      expect(t.changes.dependencies).toContain('Alt');
      expect(t.changes.heading).not.toMatch(/\d+\.\d+\.\d+/);
    }
  });
});
