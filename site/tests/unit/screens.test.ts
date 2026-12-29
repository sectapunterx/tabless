import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { palettes, screenshot, type ScreenName } from '../../src/lib/screens';
import { TOUR_VERSION } from '../../src/lib/site';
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
    for (const name of ['board', 'board-porcelain', 'quiet', 'command']) {
      expect(readme).toContain(`docs/assets/img/readme/${name}.png`);
      const img = readFileSync(capture(name));
      expect([img.readUInt32BE(16), img.readUInt32BE(20)]).toEqual([2560, 1440]);
    }
    expect(readme).toContain('https://tabless.dev/download/');
    expect(readme).toContain('/releases/latest');
    expect(readme).not.toMatch(/#whats-new|docs\/releases\/v\d|\bv?\d+\.\d+\.\d+\b/i);
  });

  it('has a public release guide for the featured version and translated examples', () => {
    const notes = readFileSync(new URL(`../../../docs/releases/v${TOUR_VERSION}.md`, import.meta.url), 'utf8');
    expect(notes).toContain('has:draft');
    expect(notes).toContain('Orchid');
    expect(notes).toContain('note --new');
    expect(copy.ru.changes.heading).toMatch(/нового/);
    expect(copy.en.changes.heading).toMatch(/new/);
  });
});
