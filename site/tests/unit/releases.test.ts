import { describe, expect, it } from 'vitest';
import { stableRelease, hasDependencyMap, megabytes, versionOf } from '../../src/lib/releases';
import { RELEASES_URL } from '../../src/lib/site';

const tag = 'v0.14.1';
const asset = (name: string) => ({
  name, size: 1_000_000, state: 'uploaded',
  browser_download_url: `${RELEASES_URL}/download/${tag}/${name}`,
});
const files = ['windows-portable.zip', 'macos.dmg', 'windows-setup.exe', 'linux-x86_64.AppImage']
  .map((suffix) => asset(`tabless-${tag}-${suffix}`));
const sums = asset('SHA256SUMS');
const api = {
  draft: false, prerelease: false, tag_name: tag,
  published_at: '2026-01-03T00:00:00Z', html_url: `${RELEASES_URL}/tag/${tag}`,
  assets: [...files, sums],
};

describe('download page release selection', () => {
  it('only shows dependency instructions for supported stable downloads', () => {
    const release = stableRelease(api)!;
    expect(hasDependencyMap(null)).toBe(false);
    expect(hasDependencyMap(stableRelease({ ...api, prerelease: true }))).toBe(false);
    for (const tag of ['v0.13.10', 'v0.14.3']) expect(hasDependencyMap({ ...release, tag })).toBe(false);
    for (const tag of ['v0.14.4', 'v0.14.10', 'v0.15.0', 'v1.0.0']) expect(hasDependencyMap({ ...release, tag })).toBe(true);
  });

  it('only offers files of this tag and publisher, installer first, with matching checksums', () => {
    const sbom = asset(`tabless-${tag}-sbom.spdx.json`);
    const extra = ['tabless-v0.8.0', 'old-brand-' + tag, 'tabless-' + tag + '-feature-a29c58a', 'unknown']
      .map((prefix) => asset(prefix + '-macos.dmg'));
    const release = stableRelease({ ...api, assets: [...extra, ...api.assets, sbom] })!;
    expect(release.packages.windows.map((a) => a.kind)).toEqual(['installer', 'portable']);
    expect(release.packages.linux.map((a) => a.kind)).toEqual(['appimage']);
    expect(release.packages.macos.map((a) => a.name)).toEqual([files[1].name]);
    expect(release.sums.url).toEqual(sums.browser_download_url);
    expect(release.sbom?.url).toEqual(sbom.browser_download_url);
    expect(stableRelease(api)?.sbom).toBeNull();
  });

  it('leaves the official release link as the only route when metadata cannot be trusted', () => {
    for (const raw of [null, [], {}, ...[
      { draft: true }, { prerelease: true }, { tag_name: tag + '-rc1' }, { published_at: '' },
      { html_url: 'https://other.invalid/' }, { assets: files }, { assets: [sums] },
      { assets: [...api.assets, sums] }, { assets: [...files, asset('SHA256SUMS-feature')] },
      { assets: [...files, { ...sums, browser_download_url: 'https://other.invalid/SHA256SUMS' }] },
      { assets: [...api.assets.slice(1), { ...files[0], size: 0 }] },
      { assets: [...api.assets.slice(1), { ...files[0], state: 'new' }] },
      { assets: [...api.assets.slice(1), asset('tabless-v0.13.10-windows-portable.zip')] },
    ].map((patch) => ({ ...api, ...patch }))]) expect(stableRelease(raw)).toBeNull();
  });
});

describe('megabytes / versionOf', () => {
  it('formats like the download page shows it', () => {
    expect(megabytes(39_715_428)).toBe('39.7');
    expect(megabytes(50_526_712)).toBe('50.5');
    expect(versionOf('v0.8.0')).toBe('0.8.0');
  });
});
