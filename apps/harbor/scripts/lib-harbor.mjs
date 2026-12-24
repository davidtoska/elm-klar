// Helpers of Harbor's browser files (COMMON 4.1). They live here until `apps/testkit/app.mjs`
// exists; then the common ones are imported from it. Everything finds things the way a person
// does: by selector the app gave on purpose (`#sign-in`), by role and visible text.
import { appDir, startHarbor } from './server.mjs';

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
