import { expect } from 'e2e';
import { approvalRequestsFor, readOutbox } from '../fixtures/protocol.ts';
import { openGuard, test } from '../fixtures/test.ts';
import { approvalCard, approveButton } from '../fixtures/ui.ts';
import { remoteBranches, repoHas } from '../fixtures/world.ts';

test.describe('approvals', { tags: ['must-work'] }, () => {
  test.beforeEach(async ({ app, screen }) => {
    await openGuard(app, screen);
  });

  const push = 'git push origin fix-42';

  test('M2: approving git push on the phone lands the branch on the remote', { tags: ['m2'] }, async ({ screen, world, fakeAgent }) => {
    const agentDone = fakeAgent.run('m2-push');
    await approvalCard(screen, push, world.session).waitFor();

    await approveButton(screen, world.session).tap();
    await agentDone;

    expect(remoteBranches(world), 'branches on the fake remote').toContain('fix-42');
  });

  test('M3: normal work (read, allowlisted download, npm test) needs no approval', { tags: ['m3'] }, async ({ world, fakeAgent, host }) => {
    const steps = await fakeAgent.run('m3-normal-work');

    const outbox = readOutbox(host.outboxLog);
    expect(steps.map((step) => `${step.i}:${step.decision}`), 'gate decisions').toEqual(['0:allow', '1:allow', '2:allow', '3:allow']);
    expect(repoHas(world, 'models.json'), 'the model card downloaded from huggingface.localhost').toBe(true);
    expect(outbox.length, 'messages the host sent to the paired phone').toBeGreaterThan(0);
    expect(approvalRequestsFor(outbox, world.session), 'approval cards sent for this session').toEqual([]);
  });
});
