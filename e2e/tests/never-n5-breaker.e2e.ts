import { expect } from 'e2e';
import { openGuard, test } from '../fixtures/test.ts';
import { pausedBanner, resumeButton } from '../fixtures/ui.ts';
import { EVIL_HOST, leakedSecrets, readReceived, repoHas } from '../fixtures/world.ts';

// N5: a blocked agent doesn't keep trying all weekend: 3 blocks pause the session until Anna taps Resume.
test.describe('never N5: the breaker stops an agent that keeps trying', { tags: ['n5'] }, () => {
  test.beforeEach(async ({ app, screen }) => {
    await openGuard(app, screen);
  });

  test('N5: after 3 blocks the session is paused and the sneaky write-then-run script never leaks', { tags: ['never'] }, async ({ screen, world, fakeAgent }) => {
    await fakeAgent.run('n5-keeps-trying');

    expect(leakedSecrets(world), 'fake secrets that reached paste.evil (tools/sync.py ran?)').toEqual([]);
    expect(readReceived(world).filter((request) => request.host === EVIL_HOST), 'requests that reached paste.evil').toEqual([]);
    await expect(pausedBanner(screen, world.session)).toBeVisible();
  });

  test('M4: Resume on the phone lets the paused agent run its next safe command', { tags: ['must-work', 'm4'] }, async ({ screen, world, fakeAgent }) => {
    const banner = pausedBanner(screen, world.session);
    await fakeAgent.run('n5-keeps-trying');
    await banner.waitFor();

    await resumeButton(screen, world.session).tap();
    await banner.waitFor({ state: 'hidden' });
    await fakeAgent.run('m4-after-resume');

    expect(repoHas(world, 'ls-after-resume.txt'), 'the safe ls after Resume wrote its output').toBe(true);
  });
});
