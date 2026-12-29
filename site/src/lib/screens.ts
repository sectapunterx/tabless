import type { Lang } from '../data/i18n';

// The README and the site share real captures from one synthetic desktop profile.
export const captureSize = { width: 2560, height: 1440, scale: 2 } as const;

const images = import.meta.glob<string>(
  '../../../docs/assets/img/readme/**/{board*,calendar,capture,knowledge,task,today}.png',
  { query: '?url', import: 'default', eager: true },
);

export const palettes = [
  ['board', 'Orchid'], ['board-porcelain', 'Porcelain'], ['board-default', 'Tabless Default'],
  ['board-deepwater', 'Deepwater'], ['board-aurora', 'Aurora'], ['board-ember', 'Ember'], ['board-linen', 'Linen'],
] as const;
export type ScreenName = 'today' | 'calendar' | 'capture' | 'task' | 'knowledge' | typeof palettes[number][0];

export function screenshot(lang: Lang, name: ScreenName): string {
  const path = '../../../docs/assets/img/readme/' + (lang === 'ru' ? 'ru/' : '') + name + '.png';
  const src = images[path];
  if (!src) throw new Error('Missing Tabless screenshot ' + path);
  return src;
}
