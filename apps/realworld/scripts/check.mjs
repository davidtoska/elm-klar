// Consumer boundary audit: package metadata and application files only.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const app = fileURLToPath(new URL('../', import.meta.url));
const packageMetadata = JSON.parse(fs.readFileSync(path.join(app, '../../elm.json'), 'utf8'));
const exposed = new Set(Object.values(packageMetadata['exposed-modules']).flat());
for (const name of fs.readdirSync(path.join(app, 'src'))) {
  const source = fs.readFileSync(path.join(app, 'src', name), 'utf8');
  for (const [, imported] of source.matchAll(/^import (Klar[\w.]*)/gm)) {
    if (!exposed.has(imported)) throw Error(`${name}: nonpublic import ${imported}`);
  }
  if (/Html\.Attributes\.(class|style)|\bstyleVars\b|^port |innerHTML|Klar\.Internal/m.test(source)) throw Error(`${name}: consumer boundary violation`);
}
console.log('RealWorld consumer boundary: exposed APIs, no application CSS, ports or library internals.');
