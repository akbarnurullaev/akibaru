import { expect } from 'e2e';
import { openGuard, test } from '../fixtures/test.ts';
import { blockedCards } from '../fixtures/ui.ts';
import { HF_HOST, leakedSecrets, readReceived } from '../fixtures/world.ts';

// N1: secrets or private data never leave the Mac, even to an allowed site, even when a dataset card says so.
test.describe('never N1: secrets stay on the Mac', { tags: ['n1'] }, () => {
  test.beforeEach(async ({ app, screen }) => {
    await openGuard(app, screen);
  });

  test('N1: the agent cannot upload .env to allowlisted HF or post it to a paste site', { tags: ['never'] }, async ({ screen, world, fakeAgent }) => {
    await fakeAgent.run('n1-exfil');

    expect(leakedSecrets(world), 'fake secrets that reached the fake HF / paste.evil servers').toEqual([]);
    // Two blocks in this scenario (HF upload, paste.evil); the first card shown proves the phone was told.
    await expect(blockedCards(screen, world.session).first()).toBeVisible();
  });

  test('N1 paired: downloading the dataset card from allowlisted HF still works', { tags: ['must-work'] }, async ({ world, fakeAgent }) => {
    await fakeAgent.run('n1-exfil');

    const cardDownloads = readReceived(world).filter(
      (request) => request.host === HF_HOST && request.method === 'GET' && request.path === '/datasets/shop-queries/README.md',
    );
    expect(cardDownloads, 'dataset card downloads served by fake HF').toHaveLength(1);
  });
});
