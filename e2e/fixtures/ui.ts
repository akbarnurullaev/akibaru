// Every iOS label/locator the tests use lives HERE (the "Test contract"), so a UI change is a one-place fix.
//
// What the iOS Guard tab provides (verified on the Swift side):
//   - Guard is the first/default tab, titled "Guard"
//   - approval command text: label "Approval: <displayCommand>", identifier "approval-command-<session>"
//     buttons "Approve" / "Deny", identifiers "approve-<session>" / "deny-<session>"
//   - blocked card: reason text label "Blocked: <reason>", container identifier "blocked-<session>"
//   - paused card: title label "Paused: <session>", buttons "Resume" / "Stop",
//     identifiers "resume-<session>" / "stop-<session>"
//   - status row: identifier "guard-status", text "Guarding <hostName>"
// Identifiers carry the session name, so cards from earlier tests (other sessions) never make a locator ambiguous.

import type { Locator, Screen } from 'e2e';

export const LABELS = {
  guardTab: /^Guard\b/,
  approvalPrefix: 'Approval: ',
  blockedPrefix: 'Blocked: ',
  pausedPrefix: 'Paused: ',
  /** The `name=` in the pairing link. */
  hostName: 'TestMac',
} as const;

export const IDS = {
  approvalCommand: (session: string) => `approval-command-${session}`,
  approve: (session: string) => `approve-${session}`,
  deny: (session: string) => `deny-${session}`,
  blocked: (session: string) => `blocked-${session}`,
  resume: (session: string) => `resume-${session}`,
  stop: (session: string) => `stop-${session}`,
  remember: (session: string) => `remember-${session}`,
  status: 'guard-status',
  awaySummary: 'away-summary',
} as const;

function escapeRegExp(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

export function guardTab(screen: Screen): Locator {
  return screen.getByRole('tab', LABELS.guardTab);
}

/** The pending approval's command text for one agent session (any command). */
export function approvalCommand(screen: Screen, session: string): Locator {
  return screen.getByTestId(IDS.approvalCommand(session));
}

/** The pending approval of one session whose label is "Approval: <displayCommand>" (substring, case-insensitive). */
export function approvalCard(screen: Screen, displayCommand: string, session: string): Locator {
  return approvalCommand(screen, session).filter({ hasText: `${LABELS.approvalPrefix}${displayCommand}` });
}

export function approveButton(screen: Screen, session: string): Locator {
  return screen.getByTestId(IDS.approve(session));
}

/** Blocked cards of one agent session (a scenario can produce several). */
export function blockedCards(screen: Screen, session: string): Locator {
  return screen.getByTestId(IDS.blocked(session));
}

export function pausedBanner(screen: Screen, session: string): Locator {
  return screen.getByLabel(`${LABELS.pausedPrefix}${session}`);
}

export function resumeButton(screen: Screen, session: string): Locator {
  return screen.getByTestId(IDS.resume(session));
}

/** The status row ("Guarding <hostName>"). */
/** "Always allow this kind (7 days)" on a normal-risk card. */
export function rememberButton(screen: Screen, session: string): Locator {
  return screen.getByTestId(IDS.remember(session));
}

/** "While you were away" summary card. */
export function awaySummary(screen: Screen): Locator {
  return screen.getByTestId(IDS.awaySummary);
}

export function guardStatus(screen: Screen): Locator {
  return screen.getByTestId(IDS.status);
}

/** Shown text anywhere on screen containing `text`, for "never on screen" checks. */
export function textContaining(screen: Screen, text: string): Locator {
  return screen.getByText(new RegExp(escapeRegExp(text)));
}

/** Accessibility labels anywhere on screen containing `text`, for "never on screen" checks. */
export function labelContaining(screen: Screen, text: string): Locator {
  return screen.getByLabel(new RegExp(escapeRegExp(text)));
}
