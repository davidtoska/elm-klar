// Helpers of Harbor's browser files (COMMON 4.1). They live here until `apps/testkit/app.mjs`
// exists; then the common ones are imported from it. Everything finds things the way a person
// does: by selector the app gave on purpose (`#sign-in`), by role and visible text.
import { appDir, startHarbor } from './server.mjs';
import { checkPage } from '../../../scripts/lib/browser.mjs';

export { appDir, startHarbor };

// Demo users of the small seed: email and password follow COMMON 1.5.
export const users = {
  morgan: { email: 'morgan@harborsupply.example', password: 'harbor-sales-1', name: 'Morgan' },
  noor: { email: 'noor@harborsupply.example', password: 'harbor-commercial-1', name: 'Noor' },
  alex: { email: 'alex@harborsupply.example', password: 'harbor-planner-1', name: 'Alex' },
  ellis: { email: 'ellis@harborsupply.example', password: 'harbor-auditor-1', name: 'Ellis' },
  drew: { email: 'drew@harborsupply.example', password: 'harbor-admin-1', name: 'Drew' },
  riley: { email: 'riley@beaconoffices.example', password: 'harbor-customer-1', name: 'Riley' },
};

// Types the address and password into the sign-in form and presses the button.
export async function fillSignIn(page, email, password) {
  await page.text('#login-email', email);
  await page.text('#login-password', password);
  await page.click('#sign-in');
}

// Opens `path` (default the root), waits for the sign-in form, signs in, and waits for the
// shell to show the person's name.
export async function harborSignIn(page, url, user, path = '/') {
  await page.navigate(url + path);
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  await fillSignIn(page, user.email, user.password);
  await page.wait(`!document.querySelector("#sign-in") && document.body.innerText.includes(${JSON.stringify(user.name)})`, `${user.name} signed in`);
}

export const see = (page, text) => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the text ${text}`);
export const gone = (page, text) => page.wait(`!document.body.innerText.includes(${JSON.stringify(text)})`, `the text ${text} gone`);

// Sign out is the last entry of the account menu.
export async function signOut(page) {
  await page.click('button[aria-label="Account menu"]');
  await page.click('[role="menuitem"]', 'Sign out');
}

// The browser's errors without the network failures a case caused on purpose (`allow`).
export function problems(page, allow = /^$/) {
  return page.errors.filter(error => !(error.source === 'network' && allow.test(error.text)));
}

// A second session from Node: { cookie, org, actor }.
export async function apiLogin(url, user, org = 'harbor') {
  const response = await fetch(url + '/api/v1/session', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Harbor-Request': '1' },
    body: JSON.stringify({ email: user.email, password: user.password, org }),
  });
  if (!response.ok) throw new Error(`sign-in of ${user.email} failed: ${response.status}`);
  const body = await response.json();
  return { cookie: response.headers.get('set-cookie').split(';')[0], org: body.org, actor: body.id };
}

// GET under the scoped prefix /api/v1/scope/{org}/{actor}/.
export async function getApi(url, session, path) {
  const response = await fetch(`${url}/api/v1/scope/${session.org}/${session.actor}/${path}`, { headers: { cookie: session.cookie } });
  return { status: response.status, body: await response.json().catch(() => null) };
}

// One command: reads the record for its revision, sends the envelope with the write header and
// a fresh id of 12+ characters.
export async function command(url, session, kind, id, action, fields = {}) {
  const base = `${url}/api/v1/scope/${session.org}/${session.actor}`;
  // An empty id is a new record: there is nothing to read.
  const read = id ? await (await fetch(`${base}/${kind}/${id}`, { headers: { cookie: session.cookie } })).json() : { record: { revision: 0 } };
  const key = `browser-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  const response = await fetch(id ? `${base}/${kind}/${id}/commands` : `${base}/${kind}`, {
    method: 'POST',
    // The command id is also the Idempotency-Key (klar-go).
    headers: { cookie: session.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': key },
    body: JSON.stringify({ id: key, action, revision: read.record.revision, fields }),
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}

// checkPage without its two false alarms here. The expander of a Klar Tree row is an unnamed
// button, but it is aria-hidden and not in the tab order (FINDINGS, H33).
export async function checkClean(page, label) {
  const hidden = await page.evaluate(`[...document.querySelectorAll('button[aria-hidden=true][tabindex="-1"]')].filter(e => e.offsetParent !== null && !e.textContent.trim() && !e.getAttribute('aria-label')).length`);
  try { await checkPage(page, label); } catch (error) {
    const found = error.message.split('\n').slice(1);
    // Elm leaves id="" on an element that had an id on the page before: no id at all.
    const unnamed = found.filter(line => line === '- unnamed button');
    const rest = found.filter(line => line !== '- unnamed button' && line.trim() !== '- id used twice:');
    if (unnamed.length > hidden) rest.push(`- ${unnamed.length - hidden} unnamed button(s)`);
    if (rest.length > 0) throw new Error(`${label}:\n${rest.join('\n')}`);
  }
}

// Texts whose colour is too close to what is painted behind them (WCAG AA: 4.5, or 3 for large
// text). Colours are read through a canvas, so any syntax counts; text over a picture or a
// gradient is left out, and so is a control that is switched off.
export const lowContrast = page => page.evaluate(`(() => {
  const ctx = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', { willReadFrequently: true });
  const cache = {};
  const rgba = c => cache[c] || (cache[c] = (() => { ctx.clearRect(0, 0, 1, 1); ctx.fillStyle = c; ctx.fillRect(0, 0, 1, 1); const [r, g, b, a] = ctx.getImageData(0, 0, 1, 1).data; return [r, g, b, a / 255]; })());
  const over = (top, under) => [0, 1, 2].map(i => top[i] * top[3] + under[i] * (1 - top[3])).concat(1);
  const light = c => { const [r, g, b] = c.map(v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }); return 0.2126 * r + 0.7152 * g + 0.0722 * b; };
  const out = new Map();
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (walk.nextNode()) {
    const text = walk.currentNode.textContent.trim(), e = walk.currentNode.parentElement;
    if (!text || !e || e.closest('[aria-disabled=true],[disabled],[aria-hidden=true],script,style,.klar-sr-only')) continue;
    const box = e.getBoundingClientRect(), style = getComputedStyle(e);
    if (box.width < 2 || box.height < 2 || style.visibility === 'hidden' || !e.checkVisibility({ opacityProperty: true })) continue;
    const layers = []; let picture = false, faded = false;
    for (let p = e; p; p = p.parentElement) {
      const s = getComputedStyle(p);
      if (s.backgroundImage !== 'none') picture = true;
      if (+s.opacity < 1) faded = true;
      const c = rgba(s.backgroundColor);
      if (c[3] > 0) { layers.push(c); if (c[3] === 1) break; }
    }
    if (picture || faded) continue;
    const behind = layers.reverse().reduce((under, c) => over(c, under), [255, 255, 255, 1]);
    const front = over(rgba(style.color), behind);
    const [a, b] = [light(front), light(behind)].sort((x, y) => y - x);
    const ratio = (a + 0.05) / (b + 0.05), size = parseFloat(style.fontSize), large = size >= 24 || (size >= 18.66 && +style.fontWeight >= 700);
    if (ratio < (large ? 3 : 4.5) - 0.02) out.set(e.className + '|' + ratio.toFixed(1), ratio.toFixed(2) + ' "' + text.slice(0, 40) + '" ' + e.tagName.toLowerCase() + '.' + String(e.className).slice(0, 60));
  }
  return [...out.values()];
})()`);
