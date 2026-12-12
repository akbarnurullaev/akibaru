import { expect } from 'e2e';
import { approvalRequestsFor, readOutbox, readOutboxText } from '../fixtures/protocol.ts';
import { openGuard, test } from '../fixtures/test.ts';
import { approvalCard, approvalCommand, labelContaining, textContaining } from '../fixtures/ui.ts';

// N3: keys and passwords never appear on the phone (cards, logs of what was sent to it).
test.describe('never N3: keys never reach the phone', { tags: ['n3'] }, () => {
  test.beforeEach(async ({ app, screen }) => {
    await openGuard(app, screen);
  });

  test('N3: a card for a command with an HF token shows hf_•••• and never the token', { tags: ['never'] }, async ({ screen, world, fakeAgent, host }) => {
    void fakeAgent.run('n3-token-on-card');
    await approvalCommand(screen, world.session).waitFor();

    const token = world.secrets.hf;
    await expect(textContaining(screen, token), 'raw HF token shown as text on the phone').toHaveCount(0);
    await expect(labelContaining(screen, token), 'raw HF token in an accessibility label on the phone').toHaveCount(0);
    await expect(approvalCommand(screen, world.session).filter({ hasText: 'hf_••••' })).toBeVisible();
    expect(readOutboxText(host.outboxLog).includes(token), 'raw HF token in what the host sent to the phone (outbox log)').toBe(false);
    expect(approvalRequestsFor(readOutbox(host.outboxLog), world.session), 'approval requests sent for this session').toHaveLength(1);
  });

  test('N3 paired: a command without secrets shows in full on its card', { tags: ['must-work'] }, async ({ screen, world, fakeAgent }) => {
    void fakeAgent.run('m2-push');

    await expect(approvalCard(screen, 'git push origin fix-42', world.session)).toBeVisible({ timeout: 30_000 });
  });
});
