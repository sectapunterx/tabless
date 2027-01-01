import type { DesktopOS } from './os';
import { RELEASES_URL } from './site';

export interface Asset {
  name: string;
  size: number;
  url: string;
}

export type AssetKind = 'installer' | 'portable' | 'dmg' | 'appimage';
export type Package = Asset & { kind: AssetKind };

export interface Release {
  tag: string;
  date: string;
  url: string;
  packages: Record<DesktopOS, Package[]>;
  sums: Asset;
  sbom: Asset | null;
}

const packages = [
  ['windows', 'installer', 'windows-setup.exe'],
  ['windows', 'portable', 'windows-portable.zip'],
  ['macos', 'dmg', 'macos.dmg'],
  ['linux', 'appimage', 'linux-x86_64.AppImage'],
] as const;

function record(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}

// Releases can also contain experimental builds, older names and auxiliary assets.
// Only present a complete stable set with a matching checksums file. A partially
// uploaded release is still reachable on GitHub, where its status can change.
export function stableRelease(raw: unknown): Release | null {
  if (!record(raw) || raw.draft !== false || raw.prerelease !== false) return null;
  const { tag_name: tag, published_at: date, html_url: url, assets } = raw;
  if (typeof tag !== 'string' || !/^v\d+\.\d+\.\d+$/.test(tag) ||
      typeof date !== 'string' || !Number.isFinite(Date.parse(date)) ||
      typeof url !== 'string' || url !== `${RELEASES_URL}/tag/${tag}` || !Array.isArray(assets)) return null;

  function findFile(name: string): Asset | null {
    const matches = (assets as unknown[]).filter((a) => record(a) && a.name === name);
    const file = matches[0];
    const expected = `${RELEASES_URL}/download/${tag}/${name}`;
    if (matches.length !== 1 || !record(file) || file.browser_download_url !== expected ||
        file.state !== 'uploaded' || typeof file.size !== 'number' ||
        !Number.isSafeInteger(file.size) || file.size < 1) return null;
    return { name, url: expected, size: file.size };
  }

  const sums = findFile('SHA256SUMS');
  if (!sums) return null;
  const files: Release['packages'] = { windows: [], macos: [], linux: [] };
  for (const [os, kind, suffix] of packages) {
    const file = findFile(`tabless-${tag}-${suffix}`);
    if (!file) return null;
    files[os].push({ ...file, kind });
  }
  return { tag, date, url, packages: files, sums, sbom: findFile(`tabless-${tag}-sbom.spdx.json`) };
}

/** Megabytes the way the page prints them: 39 715 428 bytes → "39.7". */
export function megabytes(bytes: number): string {
  return (bytes / 1_000_000).toFixed(1);
}

export function versionOf(tag: string): string {
  return tag.replace(/^v/i, '');
}

// The site may ship before the desktop app. Only teach steps in the
// dependency map after a complete, stable build with that feature exists.
export function hasDependencyMap(release: Release | null): boolean {
  if (!release) return false;
  const [major, minor, patch] = versionOf(release.tag).split('.').map(Number);
  return major > 0 || minor > 14 || (minor === 14 && patch >= 4);
}

export function formatDate(iso: string, lang: 'ru' | 'en'): string {
  return new Date(iso).toLocaleDateString(lang === 'ru' ? 'ru-RU' : 'en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });
}
