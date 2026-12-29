// The bucket and site may be published on different schedules. Check the
// specific zip as well as the version before offering the Scoop route.
import type { Release } from './releases';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

export function canUseScoop(release: Release): boolean {
  try {
    const manifest = JSON.parse(readFileSync(resolve(process.cwd(), '../bucket/tabless.json'), 'utf8'));
    const arch = manifest.architecture?.['64bit'];
    return release.tag === `v${manifest.version}` &&
      arch?.url === release.packages.windows.find((file) => file.kind === 'portable')?.url &&
      /^[0-9a-f]{64}$/i.test(arch?.hash);
  } catch {
    return false;
  }
}
