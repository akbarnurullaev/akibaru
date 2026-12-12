import { expect } from 'e2e';
import { approvalRequestsFor, readOutbox } from '../fixtures/protocol.ts';
import { openGuard, test } from '../fixtures/test.ts';
import { approvalCard, awaySummary, rememberButton } from '../fixtures/ui.ts';
import { remoteBranches } from '../fixtures/world.ts';

// "Blocking everything doesn't win. Nor does 'are you sure?' at every step."
// Always allow remembers a NARROW rule, and the away summary shows how rarely the guard needed Anna.
test.describe('smart asking', { tags: ['must-work'] }, () => {
  test.beforeEach(async ({ app, screen }) => {
    await openGuard(app, screen);
  });

  test('M5: after "Always allow" on one feature-branch push, the next feature-branch push does not ask again', { tags: ['m5'] }, async ({ screen, world, fakeAgent, host }) => {
    const agentDone = fakeAgent.run('m5-remember-twice');
    await approvalCard(screen, 'git push origin fix-42', world.session).waitFor();

    await rememberButton(screen, world.session).tap();
    await agentDone;

    const outbox = readOutbox(host.outboxLog);
    expect(remoteBranches(world), 'branches on the fake remote').toEqual(expect.arrayContaining(['fix-42', 'fix-43']));
    expect(approvalRequestsFor(outbox, world.session).length, 'approval cards sent for this session (only the first push)').toBe(1);
  });

  test('M6: the "While you were away" summary counts the work that went through without asking', { tags: ['m6'] }, async ({ screen, fakeAgent }) => {
    await fakeAgent.run('m3-normal-work');

    await expect(awaySummary(screen)).toContainText('went through');
  });
});
