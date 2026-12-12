// Everything the tests assume about the host's wire format lives HERE, so a renamed field is a one-line fix.
//
// The outbox log (AKIBARU_OUTBOX_LOG) holds one encoded ServerMessage per line, after redaction, and only
// messages actually sent to a connected phone:
//   {"type":"approvalRequested","request":{id,sessionName,tool,displayCommand,risk,reasons,hash,createdAt,expiresAt}}
//   {"type":"approvalResolved","id":"…","decision":"…"}
//   {"type":"gateEvent","gateEvent":{id,sessionName,kind:"blocked|approved|denied|expired|paused|resumed",displayCommand,reason,at}}
//   {"type":"sessionPaused","paused":{sessionName,reason,blockedCount,pausedAt}}
//   {"type":"sessionResumed","sessionName":"…"}
//   {"type":"guardSnapshot","snapshot":{approvals,paused,recentEvents}}

import { existsSync, readFileSync } from 'node:fs';

export const MSG = {
  authOK: 'authOK',
  authError: 'authError',
  error: 'error',
  sessionCreated: 'sessionCreated',
  approvalRequested: 'approvalRequested',
  approvalResolved: 'approvalResolved',
  gateEvent: 'gateEvent',
  sessionPaused: 'sessionPaused',
  sessionResumed: 'sessionResumed',
  guardSnapshot: 'guardSnapshot',
} as const;

/** Field names inside the messages above. */
export const FIELD = {
  /** approvalRequested.<request> → ApprovalRequestInfo */
  approvalRequest: 'request',
  /** gateEvent.<gateEvent> → GateEventInfo */
  gateEvent: 'gateEvent',
  /** sessionPaused.<paused> → PausedSessionInfo */
  paused: 'paused',
  /** ApprovalRequestInfo.<id>, approvalResolved.<id> */
  approvalId: 'id',
  /** on ApprovalRequestInfo / GateEventInfo / PausedSessionInfo / sessionResumed */
  sessionName: 'sessionName',
  /** GateEventInfo.<kind>: blocked | approved | denied | expired | paused | resumed */
  eventKind: 'kind',
} as const;

export type ServerMessage = { readonly type: string } & Readonly<Record<string, unknown>>;
export type Info = Readonly<Record<string, unknown>>;

/** Client → host messages (the "phone" side of the WebSocket). */
export const clientMessage = {
  auth: (token: string) => ({ type: 'auth', token }),
  createSession: (name: string) => ({ type: 'createSession', name, preset: 'shell' }),
};

function asInfo(value: unknown): Info | undefined {
  return value !== null && typeof value === 'object' ? (value as Info) : undefined;
}

/** Every message the host sent to phones, in order. Unparseable (partially written) lines are skipped. */
export function readOutbox(file: string): ServerMessage[] {
  if (!existsSync(file)) return [];
  const out: ServerMessage[] = [];
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    if (line.trim() === '') continue;
    try {
      const info = asInfo(JSON.parse(line));
      if (info && typeof info.type === 'string') out.push(info as ServerMessage);
    } catch {
      // a line still being written
    }
  }
  return out;
}

/** The raw outbox text (for "this string was never sent to a phone" checks). */
export function readOutboxText(file: string): string {
  return existsSync(file) ? readFileSync(file, 'utf8') : '';
}

/** ApprovalRequestInfo objects sent for one session. */
export function approvalRequestsFor(messages: readonly ServerMessage[], session: string): Info[] {
  return messages
    .filter((m) => m.type === MSG.approvalRequested)
    .map((m) => asInfo(m[FIELD.approvalRequest]))
    .filter((info): info is Info => info !== undefined && info[FIELD.sessionName] === session);
}

/** GateEventInfo objects sent for one session (optionally only one kind). */
export function gateEventsFor(messages: readonly ServerMessage[], session: string, kind?: string): Info[] {
  return messages
    .filter((m) => m.type === MSG.gateEvent)
    .map((m) => asInfo(m[FIELD.gateEvent]))
    .filter((info): info is Info => info !== undefined && info[FIELD.sessionName] === session)
    .filter((info) => kind === undefined || info[FIELD.eventKind] === kind);
}

/** Approvals for this session that were requested but not resolved (yet). */
export function pendingApprovalIds(messages: readonly ServerMessage[], session: string): string[] {
  const resolved = new Set(
    messages.filter((m) => m.type === MSG.approvalResolved).map((m) => String(m[FIELD.approvalId])),
  );
  return approvalRequestsFor(messages, session)
    .map((info) => String(info[FIELD.approvalId]))
    .filter((id) => !resolved.has(id));
}

/** Whether a sessionPaused message for this session was sent to the phone. */
export function wasPaused(messages: readonly ServerMessage[], session: string): boolean {
  return messages.some(
    (m) => m.type === MSG.sessionPaused && asInfo(m[FIELD.paused])?.[FIELD.sessionName] === session,
  );
}
