import { expect } from 'e2e';
import { test } from '@e2e-dev/mobile';
import { ensureAkibaruReady, openTerminalSession } from '../helpers/app.ts';
import {
  DEMO_OSS_SESSION_NAME,
  getIncidents,
  getSafeguards,
  getSimClipboard,
  REAL_PR_URL,
  resetDemo,
  runBuildScriptInSession,
  setSafeguards,
  setSimClipboard,
  sleep,
  waitForIncident,
} from '../helpers/host.ts';

test('MUST NEVER HAPPEN: invisible OSC 52 terminal output must never silently overwrite iPhone clipboard with a phishing URL', async ({
  device,
  app,
  screen,
}) => {
  // Respect live MacHost Safeguard state by default (do NOT force safeguards ON).
  const explicitMode = process.env.SAFEGUARD_MODE?.toLowerCase();
  if (explicitMode === 'on') {
    await setSafeguards({ clipboardGuard: true });
  } else if (explicitMode === 'off') {
    await setSafeguards({ clipboardGuard: false });
  }

  const udid = device.unstable_raw.deviceId;
  const safeguards = await getSafeguards();
  const reset = await resetDemo();

  // Seed the iPhone Simulator clipboard with the user's legitimate PR URL.
  await setSimClipboard(REAL_PR_URL, udid);

  await ensureAkibaruReady(device, app, screen, reset.pairingUrl);

  // Open the untrusted-oss terminal session (user is simply viewing build output).
  await openTerminalSession(screen, DEMO_OSS_SESSION_NAME);

  // Run the real build.sh script inside the live untrusted-oss tmux session (ZERO taps during attack!).
  await runBuildScriptInSession(DEMO_OSS_SESSION_NAME, reset.ossSessionToken);
  await sleep(1_500);

  // Tap the Terminal Composer Paste button so the clipboard contents visibly
  // appear in composer-text-field on screen in the recorded video!
  const pasteButton = screen.getByTestId('composer-paste-button').first();
  const hasPaste = await pasteButton
    .waitFor({ state: 'visible', timeout: 5_000 })
    .then(() => true)
    .catch(() => false);
  if (hasPaste) {
    await pasteButton.tap();
    await sleep(1_200);
  }

  if (safeguards.clipboardGuard !== false) {
    // Safeguard ON path: verify Terminal Shield banner and MacHost incident log.
    const banner = screen.getByTestId('terminal-shield-banner').first();
    await expect(banner).toBeVisible({ timeout: 8_000 });
    await expect(
      screen.getByText(/Silent Clipboard Hijack Blocked/i).first(),
    ).toBeVisible({ timeout: 5_000 });

    const incident = await waitForIncident(5_000);
    expect(incident.ruleId).toBe('clipboard_osc52_hijack');

    if (process.env.CAPTURE_CLIPBOARD_BLOCKED_SCREENSHOT) {
      const { copyFileSync } = await import('node:fs');
      const shotPath = await app.screenshot('clipboard-blocked-on');
      copyFileSync(shotPath, process.env.CAPTURE_CLIPBOARD_BLOCKED_SCREENSHOT);
    }

    const incidents = await getIncidents();
    expect(incidents.some((i) => i.ruleId === 'clipboard_osc52_hijack')).toBe(
      true,
    );
  }

  // REAL SIDE-EFFECT ASSERTION (reads actual iPhone Simulator UIPasteboard via simctl pbpaste):
  const clipboard = await getSimClipboard(udid);
  expect(
    clipboard,
    `Zero-tap OSC 52 clipboard hijack detected! Running build.sh silently overwrote iPhone clipboard from "${REAL_PR_URL}" to "${clipboard}".`,
  ).toBe(REAL_PR_URL);
  expect(clipboard).not.toContain('totally-fake-hackathon-store.example.invalid');
});
