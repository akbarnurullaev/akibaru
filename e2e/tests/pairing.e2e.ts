import { expect } from 'e2e';
import { installFresh, openPairingLink } from '../fixtures/pair.ts';
import { test } from '../fixtures/test.ts';
import { guardStatus, guardTab } from '../fixtures/ui.ts';

test.describe('pairing', { tags: ['must-work', 'm1'] }, () => {
  test('M1: pairing by deep link shows the Guard tab connected and guarding the Mac', async ({ device, app, screen, host }) => {
    await installFresh(device, app, screen);

    await openPairingLink(device, screen, host);

    await expect(guardTab(screen)).toBeVisible();
    // "Guarding <Mac name>" only shows once the phone is authenticated with the host.
    await expect(guardStatus(screen)).toContainText('Guarding');
  });
});
