import assert from 'node:assert/strict';
import test from 'node:test';
import { fetchCatalog } from './youtube.ts';

test('YouTube sync rejects an oversized provider response before parsing it', async () => {
  const body = JSON.stringify({ items: [{ unexpected: 'x'.repeat(5 * 1024 * 1024) }] });
  await assert.rejects(
    fetchCatalog('synthetic-key', null, '@test', async () => new Response(body)),
    { message: 'YouTube response too large' },
  );
});
