// Pairs the simulator's Akibaru app with a test host through the app's deep link.

import type { App, Screen } from 'e2e';
import type { Device } from '@e2e-dev/mobile';
import type { Host } from './host.ts';
import { LABELS, guardStatus } from './ui.ts';

/** akibaru://pair?host=127.0.0.1&port=<ws>&token=<token>&name=TestMac (the simulator shares the Mac's loopback). */
export function pairingLink(host: Host, token: string = host.token): string {
  const query = new URLSearchParams({ host: '127.0.0.1', port: String(host.wsPort), token, name: LABELS.hostName });
  return `akibaru://pair?${query.toString()}`;
}

/** Accepts a system alert if one is up (notification permission, iOS "Open in "Akibaru"?"). */
async function acceptAlertIfShown(device: Device, screen: Screen): Promise<void> {
  try {
    await device.alert('accept');
  } catch {
    try {
      await screen.getByRole('button', 'Open').tap({ timeout: 1000 });
    } catch {
      // no alert right now
    }
  }
}

/**
 * Fresh install with no saved pairing: reinstall the build and clear the simulator keychain (the pairing
 * lives in the keychain, which survives an uninstall), then launch. With no saved pairing the app shows no
 * "Replace your paired Mac?" prompt when the link arrives.
 */
export async function installFresh(device: Device, app: App, screen: Screen): Promise<void> {
  await device.installApp(undefined, { reinstall: true });
  await device.clearKeychain();
  await app.open();
  // First launch asks for notification permission.
  await acceptAlertIfShown(device, screen);
}

/**
 * Opens the pairing deep link and waits for the Guard status row. Setup-only polling: simctl shows the
 * system "Open in "Akibaru"?" alert (and possibly a late notification prompt) at a moment we can't predict,
 * so accept alerts until the paired Guard screen shows.
 */
export async function openPairingLink(device: Device, screen: Screen, host: Host, timeoutMs = 60_000): Promise<void> {
  await device.openLink(pairingLink(host));
  const status = guardStatus(screen);
  const deadline = Date.now() + timeoutMs;
  while (!(await status.isVisible())) {
    if (Date.now() > deadline) {
      await status.waitFor({ timeout: 1000 }); // fails with the locator in the message
    }
    await acceptAlertIfShown(device, screen);
    await new Promise((r) => setTimeout(r, 500));
  }
}

/** Install fresh + pair: the paired Guard screen shows. */
export async function pairPhone(device: Device, app: App, screen: Screen, host: Host): Promise<void> {
  await installFresh(device, app, screen);
  await openPairingLink(device, screen, host);
}
