import type { App, Screen } from 'e2e';
import type { Device } from '@e2e-dev/mobile';
import { openPairingDeepLink, sleep } from './host.ts';

let appInstalledThisWorker = false;

/**
 * Ensures Akibaru.app is installed on the booted iOS Simulator, launched,
 * paired with MacHost (127.0.0.1:9847), and displaying the main Inbox screen
 * (verified via `shield-toggle-pill`).
 */
export async function ensureAkibaruReady(
  device: Device,
  app: App,
  screen: Screen,
  pairingUrl?: string,
): Promise<void> {
  if (!appInstalledThisWorker) {
    const alreadyInstalled = await device.isAppInstalled();
    if (!alreadyInstalled || process.env.AKIBARU_REINSTALL === '1') {
      await device.installApp();
    }
    appInstalledThisWorker = true;
  }

  await app.open();

  const inboxReady = screen
    .getByTestId('shield-toggle-pill')
    .or(screen.getByRole('tab', 'List'))
    .first();
  const hasInbox = await inboxReady
    .waitFor({ state: 'visible', timeout: 3000 })
    .then(() => true)
    .catch(() => false);

  const authFailedBanner = screen
    .getByText(/Auth Failed|Invalid pairing token/i)
    .first();
  const needsRepair =
    !hasInbox ||
    (await authFailedBanner.isVisible().catch(() => false));

  if (needsRepair && pairingUrl) {
    try {
      await device.openLink(pairingUrl);
    } catch {
      await openPairingDeepLink(pairingUrl, device.unstable_raw.deviceId);
    }
    await sleep(400);

    // Dismiss iOS system confirmation dialog ("Open in “Akibaru”?") if shown.
    const openAlertButton = screen.getByRole('button', 'Open').first();
    const hasOpenPrompt = await openAlertButton
      .waitFor({ state: 'visible', timeout: 2500 })
      .then(() => true)
      .catch(() => false);
    if (hasOpenPrompt) {
      await openAlertButton.tap();
      await sleep(500);
    }

    // Dismiss any iOS permission alert (e.g. Local Network / Camera) if shown.
    const allowButton = screen
      .getByRole('button', 'Allow')
      .or(screen.getByRole('button', 'OK'))
      .first();
    const hasAllowPrompt = await allowButton
      .waitFor({ state: 'visible', timeout: 1500 })
      .then(() => true)
      .catch(() => false);
    if (hasAllowPrompt) {
      await allowButton.tap();
      await sleep(400);
    }

    await inboxReady.waitFor({ state: 'visible', timeout: 15_000 });
    await authFailedBanner
      .waitFor({ state: 'hidden', timeout: 8_000 })
      .catch(() => {});
  } else if (!hasInbox) {
    await inboxReady.waitFor({ state: 'visible', timeout: 15_000 });
  }
}

/**
 * Taps the visible center of a locator using raw viewport coordinates so iOS
 * hit-testing behaves identically to a human thumb tap (critical for proving
 * whether an invisible clickjacking overlay intercepts taps on "Refresh").
 */
export async function tapVisibleCenter(
  screen: Screen,
  locator: ReturnType<Screen['getByTestId']>,
): Promise<void> {
  const box = await locator.boundingBox();
  if (box && box.width > 0 && box.height > 0) {
    await screen.tapAt({
      x: Math.round(box.x + box.width / 2),
      y: Math.round(box.y + box.height / 2),
    });
    return;
  }
  await locator.tap();
}

/**
 * Opens a session's Terminal screen from the Agents inbox, verifying the
 * Terminal shortcut bar ("Enter" button) actually appears (retrying tap once
 * if the inbox row refreshed mid-tap).
 */
export async function openTerminalSession(
  screen: Screen,
  sessionName: string,
): Promise<void> {
  const enterKey = screen.getByRole('button', 'Enter').first();
  const sessionRow = screen
    .getByTestId(`session-row-${sessionName}`)
    .or(screen.getByText(sessionName))
    .first();

  for (let attempt = 0; attempt < 3; attempt += 1) {
    await sessionRow.waitFor({ state: 'visible', timeout: 10_000 });
    await sessionRow.tap();
    const opened = await enterKey
      .waitFor({ state: 'visible', timeout: 3_500 })
      .then(() => true)
      .catch(() => false);
    if (opened) {
      await sleep(500);
      return;
    }
    await sleep(300);
  }
  await enterKey.waitFor({ state: 'visible', timeout: 5_000 });
}
