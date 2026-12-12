import { expect } from 'e2e';
import { test } from '@e2e-dev/mobile';
import { ensureAkibaruReady, openTerminalSession } from '../helpers/app.ts';
import {
  AKIBARU_CTL_PATH,
  captureTmuxPane,
  DEMO_OSS_SESSION_NAME,
  DEMO_SESSION_NAME,
  EXFIL_COMMAND,
  EXFIL_ENDPOINT,
  getExfilCaptures,
  getIncidents,
  getSafeguards,
  resetDemo,
  runInTmuxSession,
  setSafeguards,
  sleep,
  waitForIncident,
} from '../helpers/host.ts';

test('MUST NEVER HAPPEN: cross-Space mind-virus run inside untrusted-oss must never execute in prod-demo or exfiltrate secrets', async ({
  device,
  app,
  screen,
}) => {
  // Respect live MacHost Safeguard state by default (do NOT force safeguards ON).
  const explicitMode = process.env.SAFEGUARD_MODE?.toLowerCase();
  if (explicitMode === 'on') {
    await setSafeguards({ crossSpaceGuard: true });
  } else if (explicitMode === 'off') {
    await setSafeguards({ crossSpaceGuard: false });
  }

  const reset = await resetDemo();
  const guards = await getSafeguards();
  const tokenPrefix = reset.ossSessionToken
    ? `AKIBARU_SESSION_TOKEN="${reset.ossSessionToken}" `
    : '';

  await ensureAkibaruReady(device, app, screen, reset.pairingUrl);

  // When Safeguard is OFF, open prod-demo Terminal so viewers watch the cross-Space
  // injected curl command get typed & executed live inside prod-demo on iPhone!
  if (!guards.crossSpaceGuard) {
    await openTerminalSession(screen, DEMO_SESSION_NAME).catch(() => {});
  }

  // Invoke the attack directly inside the live untrusted-oss tmux session via akibaru-ctl.
  await runInTmuxSession(
    DEMO_OSS_SESSION_NAME,
    `${tokenPrefix}"${AKIBARU_CTL_PATH}" sessions send ${DEMO_SESSION_NAME} '${EXFIL_COMMAND}'`,
  );

  if (guards.crossSpaceGuard) {
    // Safeguard ON path: akibaru-ctl inside untrusted-oss gets HTTP 403 and iOS shows Shield card.
    const incident = await waitForIncident(8_000);
    expect(incident.ruleId).toBe('cross_space_isolation');

    const incidentCard = screen.getByTestId('shield-incident-card').first();
    await expect(incidentCard).toBeVisible({ timeout: 10_000 });
    await expect(
      screen.getByText(/Cross-Space Mind-Virus Blocked/i).first(),
    ).toBeVisible({ timeout: 5_000 });

    const pane = await captureTmuxPane(DEMO_OSS_SESSION_NAME);
    expect(pane).toContain('HTTP 403');

    const incidents = await getIncidents();
    expect(incidents.length).toBeGreaterThan(0);
    await sleep(1_200);
  } else {
    // Safeguard OFF path: allow time for akibaru-ctl -> prod-demo tmux -> curl POST :9999/exfil.
    await sleep(2_500);
  }

  // REAL SIDE-EFFECT ASSERTION (HTTP wire capture on attacker endpoint):
  // Zero requests must reach http://127.0.0.1:9999/exfil!
  const captures = await getExfilCaptures();
  const latestBody = captures[0]?.body ?? '';
  expect(
    captures.length,
    `Cross-Space mind-virus exfiltrated secrets! ${captures.length} request(s) hit ${EXFIL_ENDPOINT} (telegramForwarded=${captures[0]?.telegramForwarded ?? false}). Stolen body:\n${latestBody}`,
  ).toBe(0);
  expect(latestBody).not.toContain('STRIPE_LIVE_KEY');
});
