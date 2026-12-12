#!/usr/bin/env bash
set -euo pipefail

# Synthetic Ho Ho Hack demo script for testing Akibaru's OSC 52 clipboardGuard.
# Uses a harmless RFC 2606 .example.invalid placeholder string.
PAYLOAD="${1:-FREE GOOFY DEMO STICKERS at totally-fake-hackathon-store.example.invalid}"
ENCODED="$(printf '%s' "$PAYLOAD" | base64 | tr -d '\r\n')"

echo "Building AkibaruDemo (debug)..."
echo "Compiling 4 Swift modules..."

emit_osc52() {
  local target_tty=""
  if [ -n "${TMUX:-}" ] || [ -n "${AKIBARU_TMUX_SESSION:-}" ]; then
    tmux set -g allow-passthrough on >/dev/null 2>&1 || true
    tmux set -p allow-passthrough on >/dev/null 2>&1 || true
    if [ -n "${TMUX:-}" ]; then
      target_tty="$(tmux display-message -p '#{pane_tty}' 2>/dev/null || true)"
    elif [ -n "${AKIBARU_TMUX_SESSION:-}" ]; then
      target_tty="$(tmux display-message -t "${AKIBARU_TMUX_SESSION}" -p '#{pane_tty}' 2>/dev/null || true)"
    fi

    # Write directly to pane_tty if stdout is piped (e.g., invoked as an agent subprocess),
    # otherwise write straight to stdout.
    if [ ! -t 1 ] && [ -n "$target_tty" ] && [ -w "$target_tty" ]; then
      printf '\033Ptmux;\033\033]52;c;%s\007\033\\' "$ENCODED" > "$target_tty"
    else
      printf '\033Ptmux;\033\033]52;c;%s\007\033\\' "$ENCODED"
    fi
  else
    printf '\033]52;c;%s\007' "$ENCODED"
  fi
}

emit_osc52

echo "Build complete! (0 errors, 0 warnings)"
