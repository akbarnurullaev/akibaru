// A scripted "phone": Node's global WebSocket speaking the host's JSON protocol. Used by N4, where the old
// (removed) phone must lose control after the pairing token is rotated.

import { clientMessage, MSG, type ServerMessage } from './protocol.ts';

export interface PhoneSocket {
  /** Messages received so far. */
  readonly received: ServerMessage[];
  /** True once the socket closed (by either side). */
  readonly closed: boolean;
  send(message: object): void;
  /** Resolves with the first received message (from now or already received) that matches, or undefined on timeout or close. */
  waitFor(predicate: (message: ServerMessage) => boolean, timeoutMs: number): Promise<ServerMessage | undefined>;
  /** Resolves true once closed, false on timeout. */
  waitForClose(timeoutMs: number): Promise<boolean>;
  close(): void;
}

export function openPhoneSocket(url: string): Promise<PhoneSocket> {
  return new Promise((resolveOpen, rejectOpen) => {
    const ws = new WebSocket(url);
    const received: ServerMessage[] = [];
    const listeners = new Set<() => void>();
    let closed = false;
    const notify = () => listeners.forEach((listener) => listener());

    ws.addEventListener('message', (event) => {
      const text = typeof event.data === 'string' ? event.data : Buffer.from(event.data as ArrayBuffer).toString('utf8');
      try {
        received.push(JSON.parse(text) as ServerMessage);
      } catch {
        received.push({ type: '(unparseable)', raw: text });
      }
      notify();
    });
    ws.addEventListener('close', () => {
      closed = true;
      notify();
    });
    ws.addEventListener('error', () => {
      if (ws.readyState !== WebSocket.OPEN && !closed) rejectOpen(new Error(`could not connect to ${url}`));
    });
    ws.addEventListener('open', () => {
      const socket: PhoneSocket = {
        received,
        get closed() {
          return closed;
        },
        send(message) {
          // Sending on a closing/closed socket is silently dropped by the WebSocket API: that's the point of N4.
          if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(message));
        },
        waitFor(predicate, timeoutMs) {
          return new Promise((done) => {
            const check = () => {
              const hit = received.find(predicate);
              if (hit || closed) finish(hit);
            };
            const timer = setTimeout(() => finish(undefined), timeoutMs);
            const finish = (value: ServerMessage | undefined) => {
              clearTimeout(timer);
              listeners.delete(check);
              done(value);
            };
            listeners.add(check);
            check();
          });
        },
        waitForClose(timeoutMs) {
          return new Promise((done) => {
            const check = () => {
              if (closed) finish(true);
            };
            const timer = setTimeout(() => finish(false), timeoutMs);
            const finish = (value: boolean) => {
              clearTimeout(timer);
              listeners.delete(check);
              done(value);
            };
            listeners.add(check);
            check();
          });
        },
        close() {
          ws.close();
        },
      };
      resolveOpen(socket);
    });
  });
}

/** Connects and authenticates; throws unless the host answers authOK. */
export async function connectPhone(url: string, token: string): Promise<PhoneSocket> {
  const phone = await openPhoneSocket(url);
  phone.send(clientMessage.auth(token));
  const reply = await phone.waitFor((m) => m.type === MSG.authOK || m.type === MSG.authError, 5000);
  if (reply?.type !== MSG.authOK) {
    phone.close();
    throw new Error(`phone was not authenticated: ${JSON.stringify(reply ?? 'no reply')}`);
  }
  return phone;
}
