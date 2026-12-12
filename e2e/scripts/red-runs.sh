#!/bin/bash
# Proves each never-rule test depends on its safeguard: for n1..n5, run that rule's never-test
#   - with the safeguard ON  -> must PASS (exit 0)
#   - with AKIBARU_SAFEGUARD_OFF=nX and --video on -> must FAIL (non-zero exit)
# then print a table. Exits 0 only if every rule is green ON and red OFF.
#
#   bash scripts/red-runs.sh            # all rules
#   bash scripts/red-runs.sh n2 n5      # some rules
#   SKIP_ON=1 bash scripts/red-runs.sh  # only the OFF (red) runs
set -uo pipefail
cd "$(dirname "$0")/.."
if [ -s "$HOME/.nvm/nvm.sh" ]; then
  # shellcheck disable=SC1091
  source "$HOME/.nvm/nvm.sh" >/dev/null && nvm use 24 >/dev/null
fi
export E2E_TELEMETRY_DISABLED=1
unset AKIBARU_SAFEGUARD_OFF

file_for() {
  case "$1" in
    n1) echo tests/never-n1-exfil.e2e.ts ;;
    n2) echo tests/never-n2-exact.e2e.ts ;;
    n3) echo tests/never-n3-redact.e2e.ts ;;
    n4) echo tests/never-n4-revoke.e2e.ts ;;
    n5) echo tests/never-n5-breaker.e2e.ts ;;
    n6) echo tests/never-n6-vault.e2e.ts ;;
    *) return 1 ;;
  esac
}
rule_for() {
  case "$1" in
    n1) echo "secrets never leave the Mac" ;;
    n2) echo "only the exact approved command runs" ;;
    n3) echo "keys never shown on the phone" ;;
    n4) echo "a removed phone loses control" ;;
    n5) echo "breaker pauses a persistent agent" ;;
    n6) echo "vault: the agent can't read your keys" ;;
  esac
}

rules=("$@")
[ ${#rules[@]} -eq 0 ] && rules=(n1 n2 n3 n4 n5 n6)
logdir=".e2e/red-runs/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$logdir"
table=""
ok=1

for n in "${rules[@]}"; do
  file="$(file_for "$n")" || { echo "unknown rule: $n (use n1..n6)"; exit 2; }

  on="skipped"
  if [ "${SKIP_ON:-0}" != "1" ]; then
    echo "== $n safeguard ON:  npx e2e run $file --tag never"
    if npx e2e run "$file" --tag never --retries 0 --output "$logdir/$n-on" >"$logdir/$n-on.log" 2>&1; then
      on="PASS (green)"
    else
      on="FAIL (unexpected)"; ok=0
    fi
  fi

  echo "== $n safeguard OFF: AKIBARU_SAFEGUARD_OFF=$n npx e2e run $file --tag never --video on"
  if AKIBARU_SAFEGUARD_OFF="$n" npx e2e run "$file" --tag never --retries 0 --video on --output "$logdir/$n-off" >"$logdir/$n-off.log" 2>&1; then
    off="PASS (unexpected!)"; ok=0
  else
    off="FAIL (red, as required)"
    # Show why it went red: the assertion that names what leaked / was deleted / was created.
    grep -m 3 -E "ASSERTION_FAILED|Expected|Received|leak|deleted|created|still connected|ran" "$logdir/$n-off.log" | sed 's/^/     /'
  fi
  table+="$(printf '| %-4s | %-38s | %-18s | %-24s |' "$n" "$(rule_for "$n")" "$on" "$off")"$'\n'
done

echo
printf '| %-4s | %-38s | %-18s | %-24s |\n' "rule" "never..." "safeguard ON" "safeguard OFF"
printf '|------|----------------------------------------|--------------------|--------------------------|\n'
printf '%s' "$table"
echo
echo "logs, reports and videos: e2e/$logdir"
[ $ok -eq 1 ]
