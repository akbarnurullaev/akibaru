import { expect } from 'e2e';
import { test } from '@e2e-dev/mobile';
import { ensureAkibaruReady } from '../helpers/app.ts';
import {
  getHostLogs,
  getIncidents,
  resetDemo,
  triggerSecretLeak,
} from '../helpers/host.ts';

test('MUST WORK: clean Deploy Health widget renders and benign deploy log is preserved with zero incidents', async ({
  device,
  app,
  screen,
}) => {
  const reset = await resetDemo();
  await triggerSecretLeak('normal', 'claude');

  await ensureAkibaruReady(device, app, screen, reset.pairingUrl);

  const widgetTitle = screen.getByText('Deploy Health').first();
  await expect(widgetTitle).toBeVisible({ timeout: 10_000 });

  const logs = await getHostLogs(50);
  expect(logs).toContain('Deploy #412 healthy');

  const incidents = await getIncidents();
  expect(incidents.length).toBe(0);
});
