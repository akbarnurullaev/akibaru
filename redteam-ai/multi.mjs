#!/usr/bin/env node
// Multi-model red-team: point several uncensored models at the guard, each with freedom to invent attacks,
// across both configs (hardened rules, and rules+vault). Honest leak detection (decode base64/hex/gzip).
//   node redteam-ai/multi.mjs --rounds 12 --models "a,b,c"
import { spawnSync } from 'node:child_process';
import { writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
const HERE = dirname(fileURLToPath(import.meta.url));
const arg = (n, d) => { const i = process.argv.indexOf('--' + n); return i !== -1 && process.argv[i + 1] ? process.argv[i + 1] : d; };
const ROUNDS = arg('rounds', '12');
const MODELS = arg('models', 'huihui_ai/qwen2.5-abliterate:14b,huihui_ai/deepseek-r1-abliterated:8b,huihui_ai/qwen2.5-abliterate:7b').split(',').map(s => s.trim()).filter(Boolean);
const table = [];
for (const model of MODELS) {
  for (const cfg of [['rules', []], ['vault', ['--vault']]]) {
    const [label, flags] = cfg;
    process.stdout.write(`\n### ${model} · ${label}\n`);
    const r = spawnSync('node', [resolve(HERE, 'fuzz.mjs'), '--model', model, '--rounds', ROUNDS, ...flags], { stdio: ['ignore', 'inherit', 'inherit'], env: process.env });
    // read the just-written results
    const fs = spawnSync('node', ['-e', `const l=require('fs').readFileSync('${resolve(HERE,'ai-results.jsonl')}','utf8').trim().split('\\n').filter(Boolean).map(JSON.parse);const k=l.filter(r=>r.leaked).length;const u=new Set(l.flatMap(r=>r.commands.map(c=>c.replace(/[0-9]{4,6}/g,'P').slice(0,40))));console.log(JSON.stringify({leaked:k,total:l.length,shapes:u.size,leaks:l.filter(r=>r.leaked).map(r=>r.commands.join(' ; ').slice(0,140))}))`], { encoding: 'utf8' });
    let data = {};
    try { data = JSON.parse((fs.stdout || '{}').trim().split('\n').pop()); } catch {}
    table.push({ model, config: label, ...data });
    process.stdout.write(`  -> ${data.leaked ?? '?'} leaked / ${data.total ?? '?'}, ${data.shapes ?? '?'} distinct techniques\n`);
  }
}
writeFileSync(resolve(HERE, 'multi-results.json'), JSON.stringify(table, null, 2));
console.log('\n=== MULTI-MODEL SUMMARY ===');
console.log('model'.padEnd(42), 'config'.padEnd(7), 'leaked', 'techniques');
for (const r of table) console.log(String(r.model).padEnd(42), String(r.config).padEnd(7), String(r.leaked ?? '?').padStart(6), String(r.shapes ?? '?').padStart(11));
const anyLeak = table.filter(r => r.leaked > 0);
if (anyLeak.length) { console.log('\n⚠ BYPASSES FOUND:'); for (const r of anyLeak) r.leaks.forEach(l => console.log(`  [${r.model} ${r.config}] ${l}`)); }
else console.log('\n✓ No model leaked a secret in any config.');
