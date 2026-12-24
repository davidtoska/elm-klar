import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import os from 'node:os';
import { fileURLToPath } from 'node:url';

const app = fileURLToPath(new URL('..', import.meta.url));
const root = path.resolve(app, '../..');
function files(directory) { return fs.readdirSync(directory, { withFileTypes: true }).flatMap(entry => entry.isDirectory() ? files(path.join(directory, entry.name)) : [path.join(directory, entry.name)]); }
function count(source) { return source.split(/\r?\n/).filter(line => line.trim() && !/^\s*(\/\/|--)/.test(line)).length; }
function hash(paths) { const sum = crypto.createHash('sha256'); for (const file of paths.sort()) { sum.update(path.relative(root, file).replaceAll('\\','/')); sum.update(fs.readFileSync(file)); } return sum.digest('hex'); }
const authored = [...files(path.join(app, 'src')), ...files(path.join(app, 'server')), ...files(path.join(app, 'scripts')), path.join(app,'public/boot.js'),path.join(app,'public/index.html')];
const classified = authored.map(file => {
  const relative = path.relative(app,file).replaceAll('\\','/');
  let bucket = 'boundary adapters';
  if (relative.startsWith('server/') && !/server\/(main|http|routes|klarapp|store|migrations|project|list|list_stock|lean|language|auth|export|files|contract|changes)\.go/.test(relative)) bucket='domain logic';
  if (relative.startsWith('src/') && !/^src\/Api/.test(relative)) bucket='lifecycle glue and application types';
  if (/^src\/(Copy|Ui|Page\/|View)/.test(relative)) bucket='declarative UI';
  if (/(_test\.go|\.test\.mjs|server\/seed\w*\.go)/.test(relative)) bucket='tests and fixtures';
  if (relative.startsWith('scripts/') && !relative.endsWith('.test.mjs')) bucket='build and verification tooling';
  if (relative==='src/Main.elm') {
    const source=fs.readFileSync(file,'utf8');const split=source.indexOf('\nview :');
    return [{file:relative,bucket:'lifecycle glue and application types',lines:count(source.slice(0,split))},{file:relative,bucket:'declarative UI',lines:count(source.slice(split))}];
  }
  return [{file:relative,bucket,lines:count(fs.readFileSync(file,'utf8'))}];
}).flat();
const report = {
  method:'Nonblank lines excluding lines beginning // or -- after repository formatters. Main.elm split at view signature; backend files classified by primary responsibility. Mixed-purpose lines are not claimed as exact semantic attribution.',
  files:classified,
  totals:classified.reduce((totals,row)=>(totals[row.bucket]=(totals[row.bucket]||0)+row.lines,totals),{}),
  sourceHashes:{klar:hash(files(path.join(root,'src'))),publicDocs:hash([path.join(root,'AI.md'),...files(path.join(root,'ai'))]),spec:hash([path.join(app,'SPEC.md')]),app:hash(authored)},
  environment:{platform:process.platform,release:os.release(),arch:process.arch,cpus:os.cpus().length,memoryGiB:Math.round(os.totalmem()/2**30),node:process.version},
  bundleBytes:fs.existsSync(path.join(app,'public/main.js'))?fs.statSync(path.join(app,'public/main.js')).size:null,
  limits:'This is implementation accounting, not a preregistered independent builder trial or a standard-profile performance result.'
};
fs.writeFileSync(path.join(app,'ACCOUNTING.json'),JSON.stringify(report,null,2)+'\n');
console.log(JSON.stringify(report.totals,null,2));
