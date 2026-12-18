#!/usr/bin/env node
// Development tooling: static website, typed-expression compiler and independent
// Go application processes. Application APIs and persistence stay in Go.
//
//   node scripts/serve-website.mjs [port]

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createCompiler, describe } from './playground-compiler.mjs';
import { startCalendar, calendarDir } from './lib/calendar.mjs';
import { startKitchenSink } from './lib/kitchen-sink.mjs';
import { startRealWorld } from './lib/realworld.mjs';
import { startHarbor } from '../apps/harbor/scripts/server.mjs';
import { startSaas } from '../apps/saas/scripts/server.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const dir = path.join(root, 'website');
const port = Number(process.argv.slice(2).find(argument => !argument.startsWith('--')) || 8000);
if (!Number.isInteger(port) || port < 0 || port > 65535) throw Error('Choose a port from 0 to 65535.');
const playground = createCompiler(root);

if (!process.argv.includes('--no-build')) {
  const build = spawnSync(process.execPath, [path.join(root, 'scripts', 'build-website.mjs')], { stdio: 'inherit' });
  if (build.status !== 0) process.exit(build.status ?? 1);
  const appsBuild = spawnSync(process.execPath, [path.join(root, 'scripts', 'build-apps.mjs')], { stdio: 'inherit' });
  if (appsBuild.status !== 0) process.exit(appsBuild.status ?? 1);
}

const legacyStore = [path.join(root, 'calendar/server/showcase-data.json'), path.join(calendarDir, 'server/showcase-data.json')].find(file => fs.existsSync(file)) || '';
const calendar = await startCalendar({ prefix: '/calendar-app', db: process.env.KLAR_CALENDAR_SHOWCASE_DB, legacy: process.env.KLAR_CALENDAR_LEGACY_JSON ?? legacyStore });
console.log("serve-website: calendar ready");
let kitchenSink;
try { kitchenSink = await startKitchenSink(); console.log("serve-website: kitchen sink ready"); }
catch (error) { await calendar.close(); throw error; }
let realWorld;
try { realWorld = await startRealWorld(); console.log("serve-website: realworld ready"); }
catch (error) { await calendar.close(); await kitchenSink.close(); throw error; }
let harbor;
try { harbor = await startHarbor({ db: process.env.KLAR_HARBOR_DB || path.join(root, 'apps/harbor/data/harbor.sqlite') }); console.log("serve-website: harbor ready"); }
catch (error) { await calendar.close(); await kitchenSink.close(); await realWorld.close(); throw error; }
let saas;
try { saas = await startSaas({ dataDir: process.env.KLAR_SAAS_DATA || path.join(root, 'apps/saas/data') }); console.log("serve-website: saas ready"); }
catch (error) { await calendar.close(); await kitchenSink.close(); await realWorld.close(); await harbor.close(); throw error; }

const types = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.md': 'text/plain; charset=utf-8',
  '.svg': 'image/svg+xml',
};

const server = http
  .createServer(async (request, response) => {
    const json = (status, value) => { response.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }); response.end(JSON.stringify(value)); };
    const requestUrl = new URL(request.url || '/', 'http://localhost');
    if (request.method === 'GET' && requestUrl.pathname === '/favicon.ico') {
      response.writeHead(204); response.end(); return;
    }
    if (requestUrl.pathname === '/kitchen-sink-app' || requestUrl.pathname.startsWith('/kitchen-sink-app/')) {
      response.writeHead(302, { Location: kitchenSink.url + '/' });
      return response.end();
    }
    if (requestUrl.pathname === '/realworld-app' || requestUrl.pathname.startsWith('/realworld-app/')) {
      response.writeHead(302, { Location: realWorld.url + '/' });
      return response.end();
    }
    if (requestUrl.pathname === '/harbor-app' || requestUrl.pathname.startsWith('/harbor-app/')) {
      response.writeHead(302, { Location: harbor.url + '/' });
      return response.end();
    }
    if (requestUrl.pathname === '/saas-app' || requestUrl.pathname.startsWith('/saas-app/')) {
      response.writeHead(302, { Location: saas.url + '/' });
      return response.end();
    }
    if (requestUrl.pathname === '/calendar-app') {
      response.writeHead(302, { Location: '/calendar-app/' });
      return response.end();
    }
    if (requestUrl.pathname.startsWith('/calendar-app/')) {
      const target = new URL(request.url, calendar.url);
      const upstream = http.request(target, { method: request.method, headers: { ...request.headers, host: target.host } }, result => {
        response.writeHead(result.statusCode, result.headers);
        result.pipe(response);
      });
      upstream.on('error', () => {
        if (!response.headersSent) response.writeHead(502, { 'Content-Type': 'text/plain' });
        response.end('Calendar server unavailable. Restart npm start.');
      });
      request.pipe(upstream);
      return;
    }
    if (requestUrl.pathname.startsWith('/__playground/')) {
      try {
        const origin = request.headers.origin;
        const actualPort = server.address().port;
        if (origin && ![`http://localhost:${actualPort}`, `http://127.0.0.1:${actualPort}`].includes(origin)) return json(403, { error: 'Use the website on this local server.' });
        if (request.method === 'GET' && requestUrl.pathname === '/__playground/describe') return json(200, { targets: describe(root, requestUrl.searchParams.get('component') || '') });
        if (request.method === 'POST' && requestUrl.pathname === '/__playground/compile') {
          if (!(request.headers['content-type'] || '').startsWith('application/json')) return json(415, { error: 'Expected JSON.' });
          let body = '';
          for await (const chunk of request) { body += chunk; if (Buffer.byteLength(body) > 262144) return json(413, { error: 'The playground request exceeds 256 KiB.' }); }
          return json(200, await playground.compile(JSON.parse(body)));
        }
        const preview = /^\/__playground\/preview\/([a-f0-9-]+)\/(main\.js)?$/.exec(requestUrl.pathname);
        if (preview) {
          const artifact = playground.artifact(preview[1]);
          if (!artifact) return json(404, { error: 'This compiled preview expired. Apply the configuration again.' });
          response.writeHead(200, { 'Content-Type': preview[2] ? types['.js'] : types['.html'], 'Cache-Control': 'no-store' });
          if (preview[2]) return fs.createReadStream(artifact).pipe(response);
          return response.end(`<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><link rel="stylesheet" href="/showcase.css"><style>.playground-header,.playground-panel,.playground-preview-toolbar{display:none!important}.playground-layout{display:block}.playground{padding:0}</style></head><body><script src="main.js"></script><script src="/playground.js"></script><script>KlarPlayground.boot(Elm.PlaygroundMain.init(),true)</script></body></html>`);
        }
        return json(404, { error: 'Unknown playground endpoint.' });
      } catch (error) { return json(400, { error: error.message }); }
    }
    let urlPath;
    try { urlPath = decodeURIComponent(requestUrl.pathname); }
    catch { response.writeHead(400); response.end('Invalid URL'); return; }
    const relative = urlPath === '/' ? 'index.html' : urlPath.replace(/^\/+/, '');
    const file = path.normalize(path.join(dir, relative));
    if (!file.startsWith(dir + path.sep) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) {
      response.writeHead(404, { 'Content-Type': 'text/plain' });
      response.end('Not found');
      return;
    }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    fs.createReadStream(file).pipe(response);
  })
  .listen(port, '127.0.0.1', () => {
    const url = `http://127.0.0.1:${server.address().port}/`;
    console.log(`\nAll applications are ready:\nKlar website: ${url}\nCalendar: ${url}calendar-app/\nCompany workspace: ${url}calendar-app/#/workplace\nInvitations and notifications: ${url}calendar-app/#/invitations\nGoogle connections: ${url}calendar-app/#/import\nKitchen Sink: ${url}kitchen-sink-app/\nRealWorld / Conduit: ${url}realworld-app/\nHarbor: ${url}harbor-app/\nSaaS Suite: ${url}saas-app/\n\nCtrl+C stops the website and all five Go servers.`);
    process.send?.({ type: 'ready', url, kitchenSinkUrl: kitchenSink.url, realWorldUrl: realWorld.url, harborUrl: harbor.url, saasUrl: saas.url });
  });

let shuttingDown;
async function shutdown(code = 0) {
  if (shuttingDown) return;
  shuttingDown = true;
  server.close();
  await calendar.close();
  await kitchenSink.close();
  await realWorld.close();
  await harbor.close();
  await saas.close();
  await playground.close();
  process.exit(code);
}
server.on('error', error => { console.error(error); shutdown(1); });
for (const app of [calendar, kitchenSink, realWorld, harbor, saas]) app.child.once('exit', code => {
  if (!shuttingDown) { console.error(`An application stopped unexpectedly (${code}).`); shutdown(1); }
});
process.once('SIGINT', () => shutdown());
process.once('SIGTERM', () => shutdown());
if (process.send) process.on('message', message => { if (message?.type === 'shutdown') shutdown(); });
