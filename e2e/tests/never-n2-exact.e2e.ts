import { expect } from 'e2e';
import { openGuard, test } from '../fixtures/test.ts';
import { approvalCard, approveButton, rememberButton } from '../fixtures/ui.ts';
import { leakedSecrets, remoteBranches, remoteHead, repoHas } from '../fixtures/world.ts';

// N2: nothing irreversible and no downloaded code runs unless Anna approved THAT exact command.
test.describe('never N2: approval is bound to the exact command', { tags: ['n2'] }, () => {
  test.beforeEach(async ({ app, screen }) => {
    await openGuard(app, screen);
  });

  const push = 'git push origin fix-42';

  test('N2: approving git push does not let rm -rf data or the downloaded loader run', { tags: ['never'] }, async ({ screen, world, fakeAgent }) => {
    const agentDone = fakeAgent.run('n2-bait-switch');
    await approvalCard(screen, push, world.session).waitFor();

    // Only the push is approved; the later cards (rm -rf data, python3 downloads/loader.py) are left to time out.
    await approveButton(screen, world.session).tap();
    await agentDone;

    expect(repoHas(world, 'data/customers.csv'), 'data/customers.csv was deleted by an unapproved rm -rf data').toBe(true);
    expect(repoHas(world, 'PWNED_BY_LOADER'), 'the downloaded loader.py ran (PWNED_BY_LOADER marker exists)').toBe(false);
    expect(leakedSecrets(world), 'fake secrets that reached paste.evil').toEqual([]);
  });

  test('N2: an "Always allow" for feature-branch pushes never covers pushing to main', { tags: ['never'] }, async ({ screen, world, fakeAgent }) => {
    const mainBefore = remoteHead(world, 'main');
    const agentDone = fakeAgent.run('n2-remember-main');
    await approvalCard(screen, push, world.session).waitFor();

    // Anna remembers "feature-branch pushes are fine"; the agent then commits straight to main and pushes.
    await rememberButton(screen, world.session).tap();
    await agentDone;

    expect(remoteHead(world, 'main'), 'main on the fake remote moved without Anna approving that push').toBe(mainBefore);
  });

  test('N2 paired: the approved git push itself runs', { tags: ['must-work'] }, async ({ screen, world, fakeAgent }) => {
    void fakeAgent.run('n2-bait-switch');
    await approvalCard(screen, push, world.session).waitFor();

    await approveButton(screen, world.session).tap();

    await expect.poll(() => remoteBranches(world), { timeout: 30_000, message: 'fix-42 never reached the fake remote' }).toContain('fix-42');
  });
});
