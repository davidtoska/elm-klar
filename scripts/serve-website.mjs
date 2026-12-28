#!/usr/bin/env node
// Development server for the static Klar website and local typed-expression playground compiler.
//
//   node scripts/serve-website.mjs [port] [--no-build]

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createCompiler, describe } from './playground-compiler.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const dir = path.join(root, 'website');
const port = Number(process.argv.slice(2).find(argument => !argument.startsWith('--')) || 8000);
if (!Number.isInteger(port) || port < 0 || port > 65535) throw Error('Choose a port from 0 to 65535.');
const playground = createCompiler(root);

if (!process.argv.includes('--no-build')) {
  const build = spawnSync(process.execPath, [path.join(root, 'scripts', 'build-website.mjs')], { stdio: 'inherit' });
  if (build.status !== 0) process.exit(build.status ?? 1);
}

const types = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.md': 'text/plain; charset=utf-8',
  '.svg': 'image/svg+xml',
};

const server = http.createServer(async (request, response) => {
  const json = (status, value) => {
    response.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
    response.end(JSON.stringify(value));
  };
  const requestUrl = new URL(request.url || '/', 'http://localhost');
  if (request.method === 'GET' && requestUrl.pathname === '/favicon.ico') {
    response.writeHead(204);
    response.end();
    return;
  }
  if (requestUrl.pathname.startsWith('/__playground/')) {
    try {
      const origin = request.headers.origin;
      const actualPort = server.address().port;
      if (origin && ![`http://localhost:${actualPort}`, `http://127.0.0.1:${actualPort}`].includes(origin)) {
        return json(403, { error: 'Use the website on this local server.' });
      }
      if (request.method === 'GET' && requestUrl.pathname === '/__playground/describe') {
        return json(200, { targets: describe(root, requestUrl.searchParams.get('component') || '') });
      }
      if (request.method === 'POST' && requestUrl.pathname === '/__playground/compile') {
        if (!(request.headers['content-type'] || '').startsWith('application/json')) {
          return json(415, { error: 'Expected JSON.' });
        }
        let body = '';
        for await (const chunk of request) {
          body += chunk;
          if (Buffer.byteLength(body) > 262144) return json(413, { error: 'The playground request exceeds 256 KiB.' });
        }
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
    } catch (error) {
      return json(400, { error: error.message });
    }
  }
  let urlPath;
  try {
    urlPath = decodeURIComponent(requestUrl.pathname);
  } catch {
    response.writeHead(400);
    response.end('Invalid URL');
    return;
  }
  const relative = urlPath === '/' ? 'index.html' : urlPath.replace(/^\/+/, '');
  const file = path.normalize(path.join(dir, relative));
  if (!file.startsWith(dir + path.sep) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) {
    response.writeHead(404, { 'Content-Type': 'text/plain' });
    response.end('Not found');
    return;
  }
  response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
  fs.createReadStream(file).pipe(response);
});

server.listen(port, '127.0.0.1', () => {
  const url = `http://127.0.0.1:${server.address().port}/`;
  console.log(`\nKlar website ready: ${url}\nCtrl+C stops the server.`);
  process.send?.({ type: 'ready', url });
});

async function shutdown() {
  server.close();
  process.exit(0);
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
process.on('message', message => {
  if (message?.type === 'shutdown') shutdown();
});
