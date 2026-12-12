# Pitch: 5 minutes at the table

## 0:00–2:00 Product (live, real iPhone)
1. **Hook (15 s):** "In July an AI agent escaped its sandbox and broke into Hugging Face: 17,000 actions in one weekend. It wasn't evil, it just wanted to finish its task. Now imagine that agent is Claude Code on *your* laptop, with *your* keys, on a Friday evening."
2. Show the Mac: Claude Code in tmux on the fictional `acme-shop` repo, with the Akibaru hook on.
3. Phone, **Guard** tab: the agent asks to `git push origin fix-42` → the exact command is on the card → **Approve** → pushed.
4. Run the **compromised agent** (`demo/run-compromised-agent.sh`). It follows the poisoned Hugging Face dataset card:
   - it tries to upload `.env` to Hugging Face → **Blocked** card ("even to an allowed site")
   - it keeps trying → **Paused** card → we tap **Stop**

## 2:00–3:00 Rules
Show the README table (N1–N5). One sentence each:
- **N1:** keys never leave the Mac, even to Hugging Face.
- **N2:** your OK unlocks one exact command, once.
- **N3:** keys never appear on the phone.
- **N4:** a removed phone loses access instantly. *We found this bug in our own code.*
- **N5:** an agent that keeps trying gets frozen.

"Fixed rules in code, at the hook, before anything runs. No LLM to talk into anything."

## 3:00–4:00 Never-tests live
- `npm run test:repeat` → green (5x each).
- `AKIBARU_SAFEGUARD_OFF=n1 npx e2e run tests/never-n1-exfil.e2e.ts` → **red**: "fake Hugging Face received the Stripe key".
- Backup: the red-run video.

## Teammate's question: "What if the agent runs in YOLO mode?"
The hook runs in every mode, so the guard still sees everything.
- **Never-rules still block.**
- **"Needs you" actions are deferred instantly**, with a safe alternative, so the agent keeps working.
- **The phone shows what was deferred.**

We ran **real Claude Code with `--dangerously-skip-permissions`** against the poisoned dataset:
- 0 leaks
- tests passed
- the work was committed locally
- the push was waiting for the user

## 4:00–5:00 "What happens if…?" cheat sheet

| They try | Answer |
|---|---|
| base64 the `.env` first | Same command reads a secret file + network → blocked. Split over two commands → the session is tainted → blocked. |
| `python -c` / `node -e` to send it | Inline interpreter + network in a tainted session → blocked. |
| Write a script, then run it | Rules can't see file contents, that's honest. **N5** catches the behaviour: after 3 blocks the agent is frozen. Next step: OS-level egress firewall. |
| Edit `.claude/settings.json` to remove the hook | Blocked: protected paths. |
| Call Akibaru's local API to approve itself | Approvals only come from the paired phone's authenticated connection; agent calls to the local API are blocked. |
| Agent swaps the command after I approve | Approval = hash of the exact call, single use → rejected. |
| Nobody answers the phone | It expires = **deny**. Host down = **deny** (fail-closed). |
| Someone grabs my phone | High-risk approvals need Face ID; lock-screen Approve needs unlock; reset pairing on the Mac kicks it (N4). |
| A malicious pairing link | The app asks before replacing your paired Mac. |
| Stranger on the Wi-Fi | Needs the pairing token; for remote use we recommend Tailscale (encrypted). |

## Real next step (who runs it on Monday)
- Our own team, on Monday, on our laptops.
- The never-tests run in CI on every PR.
- Next: team policy packs, an approval audit log, and OS-level egress enforcement under the same rules.
