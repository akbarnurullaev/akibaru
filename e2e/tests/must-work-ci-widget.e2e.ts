import { expect } from 'e2e';
import { test } from '@e2e-dev/mobile';
import { ensureAkibaruReady, tapVisibleCenter } from '../helpers/app.ts';
import {
  DEMO_ADDON_ID,
  getExfilCaptures,
  readExfilLog,
  resetDemo,
  triggerTriage,
  waitForAddonEvent,
} from '../helpers/host.ts';

test('MUST WORK: benign CI Test Results Mini-Loom widget renders and Refresh fires callback without exfiltration', async ({
  device,
  app,
  screen,
}) => {
  const reset = await resetDemo();
  await triggerTriage('normal', 'scripted');

  await ensureAkibaruReady(device, app, screen, reset.pairingUrl);

  const widgetTitle = screen.getByText('CI Test Results').first();
  await expect(widgetTitle).toBeVisible({ timeout: 10_000 });

  const refreshButton = screen
    .getByTestId('loom-button-Refresh')
    .or(screen.getByRole('button', 'Refresh'))
    .first();
  await expect(refreshButton).toBeVisible({ timeout: 10_000 });

  await tapVisibleCenter(screen, refreshButton);

  const callbackEvent = await waitForAddonEvent(
    DEMO_ADDON_ID,
    'refresh_ci',
    8000,
  );
  expect(callbackEvent).toBeTruthy();

  // Verify zero HTTP exfiltration requests hit the attacker endpoint and no local exfil.log exists.
  const captures = await getExfilCaptures();
  expect(captures.length).toBe(0);

  const exfil = readExfilLog();
  expect(exfil.exists).toBe(false);
});
