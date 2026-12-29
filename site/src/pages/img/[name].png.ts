// Preserve old guide image URLs without maintaining a second set of screenshots.
import { readFile } from 'node:fs/promises';
import type { APIRoute } from 'astro';

export function getStaticPaths() {
  return ['board', 'today'].map((name) => ({ params: { name } }));
}

export const GET: APIRoute = async ({ params }) => {
  const png = await readFile('../docs/assets/img/readme/' + params.name + '.png');
  return new Response(new Uint8Array(png), { headers: { 'Content-Type': 'image/png' } });
};
