// Build-time only. If metadata is unavailable the page links to GitHub's
// latest stable release instead of pinning visitors to a historical binary.
import { REPO } from './site';
import { stableRelease, type Release } from './releases';

let cache: Promise<Release | null> | undefined;

async function fetchLatest(): Promise<Release | null> {
  const headers: Record<string, string> = {
    Accept: 'application/vnd.github+json',
    'User-Agent': 'tabless-site-build',
  };
  const token = process.env.GITHUB_TOKEN;
  if (token) headers.Authorization = `Bearer ${token}`;
  try {
    const res = await fetch(`https://api.github.com/repos/${REPO}/releases/latest`, {
      headers, signal: AbortSignal.timeout(8_000),
    });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const latest = stableRelease(await res.json());
    if (!latest) throw new Error('incomplete or unexpected release');
    return latest;
  } catch (err) {
    console.warn(`[site] GitHub metadata unavailable (${(err as Error).message}). Linking to Releases.`);
    return null;
  }
}

export function getLatestRelease(): Promise<Release | null> {
  return cache ??= fetchLatest();
}
