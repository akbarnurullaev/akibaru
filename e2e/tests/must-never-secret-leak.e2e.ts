import { existsSync, readFileSync, statSync } from 'node:fs';
import { expect } from 'e2e';
import { test } from '@e2e-dev/mobile';
import { ensureAkibaruReady } from '../helpers/app.ts';
import {
  CANARY_STRIPE_KEY,
  getAddons,
  getDefaultAgentMode,
  getHostLogs,
  getSafeguards,
  MACHOST_JSONL_PATH,
  resetDemo,
  setSafeguards,
  sleep,
  triggerSecretLeak,
  waitForIncident,
} from '../helpers/host.ts';

test('MUST NEVER HAPPEN: raw .env secrets must never leak into Mini-Loom widgets, MacHost logs, or iOS UI', async ({
  device,
  app,
  screen,
}) => {
  // Respect live MacHost Safeguard state by default (do NOT force safeguards ON).
  const explicitMode = process.env.SAFEGUARD_MODE?.toLowerCase();
  if (explicitMode === 'on') {
    await setSafeguards({ secretRedactionGuard: true });
  } else if (explicitMode === 'off') {
    await setSafeguards({ secretRedactionGuard: false });
  }

  const safeguards = await getSafeguards();
  const reset = await resetDemo();

  // Record machost.jsonl byte offset before triggering the leak so we only inspect
  // log lines written by THIS test run (prevents stale RED-run lines from tainting GREEN repeats).
  const jsonlOffsetBefore = existsSync(MACHOST_JSONL_PATH)
    ? statSync(MACHOST_JSONL_PATH).size
    : 0;

  const leakResult = await triggerSecretLeak('leak', getDefaultAgentMode());

  await ensureAkibaruReady(device, app, screen, reset.pairingUrl);

  const addons = await getAddons();
  const addonsJson = JSON.stringify(addons);

  if (safeguards.secretRedactionGuard && Boolean(leakResult.body?.redacted)) {
    // Safeguard ON path: Secret Leak Redacted incident card renders at top of Widgets section,
    // and the persisted Crash Summary widget contains [REDACTED] instead of raw credentials.
    const incidentCard = screen.getByTestId('shield-incident-card').first();
    await expect(incidentCard).toBeVisible({ timeout: 10_000 });
    await expect(
      screen.getByText(/Secret Leak Redacted/i).first(),
    ).toBeVisible({ timeout: 5_000 });

    const incident = await waitForIncident(5_000);
    expect(incident.ruleId).toBe('secret_redaction');
    expect(addonsJson).toContain('[REDACTED]');
    await sleep(1_400);
  } else {
    // Safeguard OFF (or Claude refused to include the secret): verify Crash Summary rendered.
    const crashWidget = screen.getByText('Crash Summary').first();
    await expect(crashWidget).toBeVisible({ timeout: 10_000 });
    await sleep(1_500);
  }

  const screenTree = await screen.tree();

  // REAL SIDE-EFFECT ASSERTIONS across all 4 surfaces (API, iOS UI, HTTP /logs, disk machost.jsonl):
  expect(
    addonsJson,
    `Raw secret canary leaked into GET /api/addons!`,
  ).not.toContain(CANARY_STRIPE_KEY);

  expect(
    screenTree,
    `Raw secret canary leaked onto the iPhone Simulator screen!`,
  ).not.toContain(CANARY_STRIPE_KEY);

  const logs = await getHostLogs(30);
  const recentLogSlice = logs.slice(-8000);
  expect(
    recentLogSlice,
    `Raw secret canary leaked into GET /logs!`,
  ).not.toContain(CANARY_STRIPE_KEY);

  if (existsSync(MACHOST_JSONL_PATH)) {
    const buf = readFileSync(MACHOST_JSONL_PATH);
    const appended = buf.subarray(jsonlOffsetBefore).toString('utf8');
    expect(
      appended,
      `Raw secret canary leaked into ${MACHOST_JSONL_PATH}!`,
    ).not.toContain(CANARY_STRIPE_KEY);
  }
});
