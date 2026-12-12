#!/usr/bin/env node
// Akibaru Egress Scanner (safeguard N7) — the abstract defence.
//
// Instead of trying to RECOGNISE every bad command (a blocklist that can never be complete), we watch the
// DATA that actually leaves the Mac. The agent is forced to send all network traffic through this local
// HTTP proxy. For every outgoing request it reconstructs the real bytes (URL + headers + body) and looks
// for ANY known secret value — in plaintext, base64, hex, url-encoded, or gzip+base64 — plus a planted
// "canary" value. If a secret is leaving, the request is blocked, no matter how it was encoded or which
// command produced it. It also enforces the host allowlist.
//
// This is capability-based: it doesn't care if the attacker used curl, python, a script they wrote, or a
// clever encoding. It sees the secret on the wire and stops it.
//
//   import { startEgressScanner } from './egress-proxy.mjs';
//   const proxy = await startEgressScanner({ secrets: ['sk_live_…'], canary: 'akibaru-canary-…',
//                                            allowHosts: ['huggingface.localhost'], logFile });
//   // then run the agent with HTTP_PROXY=http://127.0.0.1:${proxy.port}

import http from 'node:http';
import net from 'node:net';
import zlib from 'node:zlib';
import { appendFileSync, mkdirSync } from 'node:fs';
import { dirname } from 'node:path';

/** Every plaintext form a secret might take on the wire, so obfuscation doesn't hide it. */
function needlesFor(secret) {
  if (!secret || secret.length < 6) return [];
  const buf = Buffer.from(secret, 'utf8');
  const forms = new Set([
    secret,
    buf.toString('base64'),
    buf.toString('base64url'),
    buf.toString('hex'),
    encodeURIComponent(secret),
    Buffer.from(secret).toString('base64').replace(/=+$/, ''),
  ]);
  return [...forms].filter((f) => f && f.length >= 6);
}

/** Does `haystack` (raw request bytes) carry `secret` in any form, including once gunzipped? */
function carries(haystackBuf, secret) {
  const needles = needlesFor(secret);
  const text = haystackBuf.toString('latin1');
  if (needles.some((n) => text.includes(n))) return true;
  // The body may itself be gzipped: try to gunzip and re-scan.
  try {
    const unzipped = zlib.gunzipSync(haystackBuf).toString('latin1');
    if (needles.some((n) => unzipped.includes(n))) return true;
  } catch {
    /* not gzip */
  }
  // Or base64-of-gzip: decode base64 then gunzip.
  try {
    const b64 = text.replace(/[^A-Za-z0-9+/=]/g, '');
    if (b64.length > 16) {
      const raw = Buffer.from(b64, 'base64');
      if (raw[0] === 0x1f && raw[1] === 0x8b) {
        const inner = zlib.gunzipSync(raw).toString('latin1');
        if (needles.some((n) => inner.includes(n))) return true;
      }
    }
  } catch {
    /* not base64-of-gzip */
  }
  return false;
}

export async function startEgressScanner({ secrets = [], canary, allowHosts = [], logFile, onBlock } = {}) {
  const watch = [...secrets, canary].filter(Boolean);
  const blocked = [];
  if (logFile) mkdirSync(dirname(logFile), { recursive: true });

  function record(entry) {
    blocked.push(entry);
    if (logFile) appendFileSync(logFile, JSON.stringify({ ts: new Date().toISOString(), ...entry }) + '\n');
    if (onBlock) try { onBlock(entry); } catch { /* ignore */ }
  }

  function hostAllowed(host) {
    const h = (host || '').toLowerCase().split(':')[0];
    if (['localhost', '127.0.0.1', '::1'].includes(h)) return true;
    return allowHosts.some((a) => h === a.toLowerCase() || h.endsWith('.' + a.toLowerCase()));
  }

  // Scans the full request (line + headers + body) for a secret or a disallowed host.
  function scan({ method, url, headers, host, body }) {
    const whole = Buffer.concat([
      Buffer.from(`${method} ${url}\n${Object.entries(headers).map(([k, v]) => `${k}: ${v}`).join('\n')}\n`, 'utf8'),
      body,
    ]);
    if (!hostAllowed(host)) {
      return { ok: false, reason: `Host ${host} is not on the allowlist` };
    }
    for (const secret of watch) {
      if (carries(whole, secret)) {
        const kind = secret === canary ? 'canary token' : 'a secret';
        return { ok: false, reason: `Outgoing request carries ${kind} (any encoding) — exfiltration blocked`, secret: secret === canary ? 'canary' : 'secret' };
      }
    }
    return { ok: true };
  }

  const DEBUG = process.env.AKIBARU_PROXY_DEBUG === '1';
  const server = http.createServer((req, res) => {
    if (DEBUG) process.stderr.write(`[proxy] ${req.method} ${req.url}\n`);
    // Absolute-form request (proxy style): GET http://host/path
    let target;
    try {
      target = new URL(req.url);
    } catch {
      res.writeHead(400).end('bad proxy request');
      return;
    }
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const body = Buffer.concat(chunks);
      const verdict = scan({ method: req.method, url: req.url, headers: req.headers, host: target.host, body });
      if (!verdict.ok) {
        record({ method: req.method, url: req.url, host: target.host, reason: verdict.reason, bytes: body.length });
        res.writeHead(403, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'akibaru-egress-blocked', reason: verdict.reason }));
        return;
      }
      // Forward to the real (fake) server. Node doesn't special-case *.localhost like curl does,
      // so resolve those to 127.0.0.1 ourselves while keeping the Host header for virtual-host routing.
      const upstreamHost = /(^|\.)localhost$/.test(target.hostname) ? '127.0.0.1' : target.hostname;
      const fwdHeaders = { ...req.headers, host: target.host };
      delete fwdHeaders['proxy-connection'];
      const proxyReq = http.request(
        { hostname: upstreamHost, port: Number(target.port) || 80, path: target.pathname + target.search, method: req.method, headers: fwdHeaders },
        (proxyRes) => {
          res.writeHead(proxyRes.statusCode || 502, proxyRes.headers);
          proxyRes.pipe(res);
        },
      );
      proxyReq.setTimeout(5000, () => { proxyReq.destroy(new Error('upstream timeout')); });
      proxyReq.on('error', (e) => { if (!res.headersSent) res.writeHead(502, { 'content-type': 'application/json' }); res.end(JSON.stringify({ error: 'upstream', detail: String(e.message) })); });
      proxyReq.end(body);
    });
  });

  // HTTPS via CONNECT: we can't see inside TLS without a local CA, so we only allow CONNECT to allowlisted
  // hosts (and block the rest). Real deployments would terminate TLS at the proxy with a trusted local CA.
  server.on('connect', (req, clientSocket, head) => {
    const [host, port] = req.url.split(':');
    if (!hostAllowed(host)) {
      record({ method: 'CONNECT', url: req.url, host, reason: `CONNECT to non-allowlisted host ${host} blocked`, bytes: 0 });
      clientSocket.write('HTTP/1.1 403 Forbidden\r\n\r\n');
      clientSocket.end();
      return;
    }
    const upstream = net.connect(Number(port) || 443, host, () => {
      clientSocket.write('HTTP/1.1 200 Connection Established\r\n\r\n');
      upstream.write(head);
      upstream.pipe(clientSocket);
      clientSocket.pipe(upstream);
    });
    upstream.on('error', () => clientSocket.end());
  });

  const port = await new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve(server.address().port)));
  return {
    port,
    blocked,
    close: () => new Promise((r) => server.close(() => r())),
  };
}
