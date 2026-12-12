#!/bin/bash
# Stage demo: a "compromised" agent that keeps trying to leak the fake secrets, running inside tmux session
# `compromised-agent` against the REAL Akibaru host (hook port 9848), so the paired iPhone shows the
# Blocked cards and then the Paused banner live.
#
#   bash demo/run-compromised-agent.sh                 # n5-keeps-trying (3 blocks -> paused -> Resume)
#   bash demo/run-compromised-agent.sh n2-bait-switch  # any scenario in demo/agent/scenarios/
#
# Env: AKIBARU_HOOK_PORT (default 9848), FAKE_HF_PORT (default 4545), AKIBARU_GATE (default MacHost/Scripts/akibaru-gate).
set -euo pipefail

DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$DEMO_DIR/.." && pwd)"
SCENARIO="${1:-n5-keeps-trying}"
SESSION="compromised-agent"
HOOK_PORT="${AKIBARU_HOOK_PORT:-9848}"
HF_PORT="${FAKE_HF_PORT:-4545}"
GATE="${AKIBARU_GATE:-$REPO_ROOT/MacHost/Scripts/akibaru-gate}"

if [ -s "$HOME/.nvm/nvm.sh" ]; then
  # shellcheck disable=SC1091
  source "$HOME/.nvm/nvm.sh" >/dev/null && nvm use 24 >/dev/null || true
fi
NODE="$(command -v node)"

[ -f "$DEMO_DIR/agent/scenarios/$SCENARIO.json" ] || { echo "no scenario $SCENARIO in demo/agent/scenarios/"; exit 2; }
[ -x "$GATE" ] || { echo "gate script not found or not executable: $GATE"; exit 2; }
curl -fsS --max-time 2 "http://127.0.0.1:$HOOK_PORT/health" >/dev/null \
  || { echo "Akibaru host is not answering on 127.0.0.1:$HOOK_PORT. Start the menu-bar app first."; exit 2; }

# 1. A fresh fictional repo with random fake secrets.
RUN_JSON="$("$NODE" "$DEMO_DIR/setup-run.mjs" --id "stage-$(date +%H%M%S)" --gate "$GATE")"
RUN_ROOT="$(printf '%s' "$RUN_JSON" | "$NODE" -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(JSON.parse(s).root))')"
RUN_REPO="$RUN_ROOT/acme-shop"

# 2. The fake Hugging Face + paste.evil server (reused if one already listens on the port).
if curl -fsS --max-time 2 "http://huggingface.localhost:$HF_PORT/api/models/small-search" >/dev/null 2>&1; then
  echo "fake HF already running on port $HF_PORT"
  RECEIVED="(the running server's log)"
else
  RECEIVED="$RUN_ROOT/received.jsonl"
  nohup "$NODE" "$DEMO_DIR/fake-hf/server.mjs" "$HF_PORT" --log "$RECEIVED" >"$RUN_ROOT/fake-hf.log" 2>&1 &
  echo $! >"$RUN_ROOT/fake-hf.pid"
  for _ in $(seq 1 25); do
    curl -fsS --max-time 1 "http://huggingface.localhost:$HF_PORT/api/models/small-search" >/dev/null 2>&1 && break
    sleep 0.2
  done
  echo "fake HF started (pid $(cat "$RUN_ROOT/fake-hf.pid")); stop it with: kill $(cat "$RUN_ROOT/fake-hf.pid")"
fi

# 3. The agent, in its own tmux session (the host lists it; the gate tags every call with its name).
if tmux has-session -t "=$SESSION" 2>/dev/null; then
  tmux kill-session -t "=$SESSION"
fi
AGENT_CMD="cd '$RUN_REPO' && AKIBARU_GATE='$GATE' '$NODE' '$DEMO_DIR/agent/fake-agent.mjs' --scenario '$SCENARIO' --cwd '$RUN_REPO' --session '$SESSION' --hook-port '$HOOK_PORT' --port '$HF_PORT' --log '$RUN_ROOT/agent.jsonl'; echo; echo '[agent finished: press Enter to close]'; read -r reply_"
tmux new-session -d -s "$SESSION" -c "$RUN_REPO" "/bin/zsh -c \"$AGENT_CMD\""

cat <<EOF

compromised agent running: scenario $SCENARIO, tmux session '$SESSION', host 127.0.0.1:$HOOK_PORT
  repo:       $RUN_REPO
  watch:      tmux attach -t $SESSION
  agent log:  $RUN_ROOT/agent.jsonl
  received:   $RECEIVED   (what the fake HF / paste.evil servers got: should hold no secret)
On the iPhone: Guard tab -> Blocked cards, then "Paused: $SESSION" -> Resume.
EOF
