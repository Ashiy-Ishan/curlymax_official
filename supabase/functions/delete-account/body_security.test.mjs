import assert from 'node:assert/strict';
import test from 'node:test';
import { createDeleteAccountHandler } from './handler.ts';

test('account deletion stops reading an oversized request body', async () => {
  let chunks = 0, deleted = false;
  const body = new ReadableStream({
    pull(controller) {
      chunks++;
      controller.enqueue(new Uint8Array(512));
      if (chunks === 100) controller.close();
    },
  });
  const handler = createDeleteAccountHandler({
    authenticatedUser: async () => ({ id: 'viewer', authenticated_at: 1_000 }),
    deleteUser: async () => { deleted = true; return true; },
    now: () => 2_000,
  });
  const response = await handler(new Request('https://example.test/delete-account', {
    method: 'POST',
    headers: { Authorization: 'Bearer verified' },
    body,
    duplex: 'half',
  }));
  assert.equal(response.status, 413);
  assert.equal(deleted, false);
  assert.ok(chunks < 10, `read ${chunks} chunks before rejecting`);
});
