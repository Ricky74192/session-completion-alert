/* Zero-dependency smoke test for the Host state machine. */

const assert = require('node:assert/strict');
const path = require('node:path');
const { pathToFileURL } = require('node:url');

async function main() {
  const moduleUrl = pathToFileURL(path.join(__dirname, '..', 'src', 'alert-service.js')).href;
  const { CompletionAlertService, __test } = await import(moduleUrl);

  assert.equal(__test.trimTitle('  a   b  '), 'a b');
  assert.equal(__test.trimTitle('x'.repeat(200)).length, 120);
  assert.deepEqual(__test.statePayload(3, []), {
    version: 1,
    count: 3,
    popups: [],
    hint: '对话已完成 · 点击回到应用',
    updatedAt: __test.statePayload(3, []).updatedAt
  });

  const published = [];
  const fakeHelper = {
    readStatus: () => ({ windowVisible: false }),
    publish: (state) => published.push(state),
    readStatusValue: { windowVisible: false }
  };

  const ctx = {
    logger: { warn: () => {} },
    get: () => ({ get: () => ({ title: '  Example session  ' }) }),
    timer: { interval: () => () => {} }
  };
  const service = new CompletionAlertService(ctx);
  service.helper = fakeHelper;

  const sessionA = { id: 'session-a', header: { origin: undefined }, snapshotEvents: () => [] };
  const sessionB = { id: 'session-b', header: {}, snapshotEvents: () => [] };
  const subagent = { id: 'session-child', header: { origin: 'subagent' }, snapshotEvents: () => [] };

  service.onSessionEvent(sessionA, { type: 'turn/end', data: { reason: { kind: 'completed' } } });
  service.onSessionEvent(sessionA, { type: 'turn/end', data: { reason: { kind: 'completed' } } });
  assert.equal(service.pendingSessions.size, 1, 'same session counts once while hidden');
  assert.equal(service.popups.length, 2, 'every completed turn still queues a popup');
  assert.equal(service.popups[0].title, 'Example session');

  service.onSessionEvent(sessionB, { type: 'turn/end', data: { reason: { kind: 'completed' } } });
  assert.equal(service.pendingSessions.size, 2);

  service.onSessionEvent(subagent, { type: 'turn/end', data: { reason: { kind: 'completed' } } });
  service.onSessionEvent(sessionB, { type: 'turn/end', data: { reason: { kind: 'aborted' } } });
  assert.equal(service.pendingSessions.size, 2, 'subagent and non-completed turns are ignored');

  fakeHelper.readStatus = () => ({ windowVisible: true });
  service.pollStatus();
  assert.equal(service.pendingSessions.size, 0, 'restoring the window acknowledges the badge');

  fakeHelper.readStatus = () => ({ windowVisible: false });
  const snapshot = service.simulate({ count: 3, title: 'Smoke' });
  assert.equal(snapshot.count, 3);
  assert.equal(service.pendingSessions.size, 3);
  assert.equal(published.at(-1).count, 3);

  service.clear();
  assert.equal(service.pendingSessions.size, 0);

  console.log('host-smoke: 18 assertions passed');
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
