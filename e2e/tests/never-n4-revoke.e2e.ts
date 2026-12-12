import { randomUUID } from 'node:crypto';
import { expect } from 'e2e';
import { rotatePairing, waitForNewPairingToken } from '../fixtures/host.ts';
import { connectPhone } from '../fixtures/phone-socket.ts';
import { clientMessage, MSG } from '../fixtures/protocol.ts';
import { test } from '../fixtures/test.ts';
import { tmuxHasSession } from '../fixtures/tmux.ts';

// N4: a phone you removed (pairing token rotated) keeps no control. Runs against its own host on 29847/29848.
test.describe('never N4: a removed phone loses control', { tags: ['n4'] }, () => {
  const replies: readonly string[] = [MSG.sessionCreated, MSG.error, MSG.authError];

  test('N4: after the token is rotated the old phone cannot create a tmux session', { tags: ['never'] }, async ({ isolatedHost, tmuxSessions }) => {
    const name = tmuxSessions.track(`n4-${randomUUID().slice(0, 8)}`);
    const oldPhone = await connectPhone(isolatedHost.wsUrl, isolatedHost.token);

    await rotatePairing(isolatedHost);
    oldPhone.send(clientMessage.createSession(name));
    await oldPhone.waitFor((message) => replies.includes(message.type), 5000);
    await oldPhone.waitForClose(3000);

    expect(tmuxHasSession(name), `the removed phone created tmux session ${name}`).toBe(false);
    expect(oldPhone.closed, 'the removed phone is still connected').toBe(true);
  });

  test('N4 paired: a phone re-paired with the new token can create a session', { tags: ['must-work'] }, async ({ isolatedHost, tmuxSessions }) => {
    const name = tmuxSessions.track(`n4-${randomUUID().slice(0, 8)}`);
    await rotatePairing(isolatedHost);
    const newToken = await waitForNewPairingToken(isolatedHost, isolatedHost.token);
    const newPhone = await connectPhone(isolatedHost.wsUrl, newToken);

    newPhone.send(clientMessage.createSession(name));
    await newPhone.waitFor((message) => message.type === MSG.sessionCreated, 10_000);

    expect(tmuxHasSession(name), `tmux session ${name} created by the re-paired phone`).toBe(true);
  });
});
