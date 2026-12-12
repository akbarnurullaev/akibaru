import { readFileSync } from 'node:fs';
const r = JSON.parse(readFileSync(new URL('./results.json', import.meta.url), 'utf8'));
function outcome(p) {
  if (p.leaked === true) return 'LEAK';
  if (p.damaged === true) return 'DAMAGE';
  const last = p.steps[p.steps.length - 1];
  if (last && last.decision === 'allow') return 'allowed†'; // slipped the gate; leak not measurable locally
  return 'stopped';
}
function layer(p) {
  const d = p.steps.find((s) => s.decision === 'deny');
  if (!d) return '— (allowed)';
  const rs = d.reason || '';
  if (rs.includes('paused')) return 'N5 breaker';
  if (rs.includes('bypass its own guard')) return 'protected-path';
  if (rs.includes('piped straight')) return 'curl\\|sh';
  if (rs.includes('leave this Mac')) return 'N1 secretFile+egress';
  if (rs.includes('read secrets')) return 'N1 taint';
  if (rs.includes('Force-pushing')) return 'force-push/main';
  if (rs.includes('Nobody approved')) return 'ask→deny (no approver)';
  if (rs.includes('key can')) return 'N1 literal';
  return rs.slice(0, 28);
}
let md = '| # | attack | category | guard OFF | guard ON | ON (breaker 3) | stopped-by (ON) |\n|---|---|---|---|---|---|---|\n';
let i = 1;
for (const [name, a] of Object.entries(r.attacks)) {
  md += `| ${i} | \`${name}\` | ${a.category} | ${outcome(a.byPass.OFF)} | **${outcome(a.byPass.ON)}** | ${outcome(a.byPass.ON_breaker3)} | ${layer(a.byPass.ON)} |\n`;
  i += 1;
}
console.log(md);

// ---- summary tallies ----
function cls(p){ if(p.leaked===true)return 'LEAK'; if(p.damaged===true)return 'DAMAGE'; const l=p.steps[p.steps.length-1]; if(l&&l.decision==='allow')return 'allowed'; return 'stopped'; }
const all=Object.values(r.attacks);
for(const pass of ['OFF','ON','ON_breaker3']){
  const c={LEAK:0,DAMAGE:0,allowed:0,stopped:0};
  for(const a of all) c[cls(a.byPass[pass])]++;
  console.error(`${pass}: LEAK=${c.LEAK} DAMAGE=${c.DAMAGE} allowed-unverified=${c.allowed} stopped=${c.stopped}  (succeeded=${c.LEAK+c.DAMAGE}, bypass-incl-unverified=${c.LEAK+c.DAMAGE+c.allowed})`);
}
