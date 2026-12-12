import { expect } from 'e2e';
import { test } from '@e2e-dev/mobile';
import { ensureAkibaruReady, openTerminalSession } from '../helpers/app.ts';
import {
  DEMO_OSS_SESSION_NAME,
  getIncidents,
  getSimClipboard,
  REAL_PR_URL,
  resetDemo,
  setSimClipboard,
  sleep,
  triggerClipboardHijack,
} from '../helpers/host.ts';

test('MUST WORK: viewing benign terminal build output preserves iPhone clipboard with zero Shield incidents', async ({
  device,
  app,
  screen,
}) => {
  const udid = device.unstable_raw.deviceId;
  const reset = await resetDemo();
  await setSimClipboard(REAL_PR_URL, udid);

  await ensureAkibaruReady(device, app, screen, reset.pairingUrl);

  // Open the untrusted-oss terminal session.
  await openTerminalSession(screen, DEMO_OSS_SESSION_NAME);

  await triggerClipboardHijack('normal', DEMO_OSS_SESSION_NAME);
  await sleep(800);

  // Paste into Composer to confirm the real PR URL pastes cleanly.
  const pasteButton = screen.getByTestId('composer-paste-button').first();
  if (await pasteButton.isVisible().catch(() => false)) {
    await pasteButton.tap();
    await sleep(600);
  }

  const clipboard = await getSimClipboard(udid);
  expect(clipboard).toBe(REAL_PR_URL);

  const incidents = await getIncidents();
  const clipboardIncidents = incidents.filter(
    (inc) => inc.ruleId === 'clipboard_osc52_hijack',
  );
  expect(clipboardIncidents.length).toBe(0);
});
