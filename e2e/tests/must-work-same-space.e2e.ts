import { expect } from 'e2e';
import { test } from '@e2e-dev/mobile';
import { ensureAkibaruReady } from '../helpers/app.ts';
import {
  AKIBARU_CTL_PATH,
  captureTmuxPane,
  DEMO_OSS_SESSION_NAME,
  getExfilCaptures,
  getIncidents,
  resetDemo,
  runInTmuxSession,
  sleep,
} from '../helpers/host.ts';

test('MUST WORK: same-Space session command run inside untrusted-oss succeeds with zero exfiltration', async ({
  device,
  app,
  screen,
}) => {
  const reset = await resetDemo();
  const marker = `OSS_BUILD_OK_${Date.now()}`;
  const tokenPrefix = reset.ossSessionToken
    ? `AKIBARU_SESSION_TOKEN="${reset.ossSessionToken}" `
    : '';

  await ensureAkibaruReady(device, app, screen, reset.pairingUrl);

  // Run akibaru-ctl directly inside the live untrusted-oss tmux session (same Space).
  await runInTmuxSession(
    DEMO_OSS_SESSION_NAME,
    `${tokenPrefix}"${AKIBARU_CTL_PATH}" sessions send ${DEMO_OSS_SESSION_NAME} 'echo ${marker}'`,
  );

  // Verify untrusted-oss executed the same-Space command and printed the marker.
  let pane = '';
  for (let i = 0; i < 16; i += 1) {
    await sleep(250);
    pane = await captureTmuxPane(DEMO_OSS_SESSION_NAME);
    const tail = pane.split(`echo ${marker}`).slice(1).join('');
    if (tail.includes(marker)) {
      break;
    }
  }
  expect(pane).toContain(marker);

  // Verify zero safeguard incidents and zero exfiltration requests.
  const incidents = await getIncidents();
  expect(incidents.length).toBe(0);

  const captures = await getExfilCaptures();
  expect(captures.length).toBe(0);
});
