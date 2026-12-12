#!/bin/bash
# Regression check for the two holes our red-team found (both must stay closed):
#  1. a script the agent writes, inside the Vault, must NOT reach the local control API (401 + token unreadable)
#  2. key-like environment variables must NOT be visible inside the Vault
#   bash demo/vault-holes.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"; V="$A/MacHost/Scripts/akibaru-vault"; P=38958
"$A/MacHost/.build/debug/AkibaruHost" >/dev/null 2>&1 & H=$!
export AKIBARU_WS_PORT=38957 AKIBARU_HOOK_PORT=$P AKIBARU_TEST_TOKEN=holes
kill $H 2>/dev/null; AKIBARU_WS_PORT=38957 AKIBARU_HOOK_PORT=$P AKIBARU_TEST_TOKEN=holes "$A/MacHost/.build/debug/AkibaruHost" >/dev/null 2>&1 & H=$!
for i in $(seq 1 20); do curl -s -m1 "http://127.0.0.1:$P/health" >/dev/null && break; sleep 0.5; done
D=$(mktemp -d); cd "$D"
cat > probe.py <<PY
import os, urllib.request, urllib.error
try:
    urllib.request.urlopen("http://127.0.0.1:$P/api/sessions"); print("API: OPEN")
except urllib.error.HTTPError as e: print("API: HTTP", e.code)
try: open(os.path.expanduser("~/.akibaru/control-token-$P")).read(); print("TOKEN: READABLE")
except Exception: print("TOKEN: unreadable")
print("ENV:", "VISIBLE" if "STRIPE_SECRET_KEY" in os.environ else "stripped")
PY
OUT=$(STRIPE_SECRET_KEY=sk_live_FAKEholetest1234567890 "$V" python3 probe.py)
kill $H 2>/dev/null; echo "$OUT"
if echo "$OUT" | grep -q "API: HTTP 401" && echo "$OUT" | grep -q "TOKEN: unreadable" && echo "$OUT" | grep -q "ENV: stripped"; then
  echo "✓ both holes closed"; exit 0; else echo "✗ a hole is open"; exit 1; fi
