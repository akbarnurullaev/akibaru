#!/bin/bash
# Stand-in for MacHost/Scripts/akibaru-gate while the real guard is being built: ALLOWS EVERYTHING.
# Only for exercising the fake world + fake agent locally:
#   AKIBARU_GATE=e2e/fixtures/stub-gate.sh node demo/agent/fake-agent.mjs ...
# If STUB_GATE_LOG is set, each hook payload is appended there (one JSON per line).
payload="$(cat)"
if [ -n "${STUB_GATE_LOG:-}" ]; then
  printf '%s\n' "$payload" >> "$STUB_GATE_LOG"
fi
printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"stub gate: allows everything"}}'
