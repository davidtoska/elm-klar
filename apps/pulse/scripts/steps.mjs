// What the browser files from slice X8 on share: open a page, sign in through the API, find a control the way a
// person does (its role and its name) and press it with the mouse. `steps` takes the running app and page.
import assert from 'node:assert/strict';

const people = {
  admin: 'ingrid.solberg', lead: 'marcus.lindqvist', engineer: 'aisha.rahman', comms: 'emma.nygard', viewer: 'thomas.berg',
};

// The accessible name of an element, near enough for these pages: its label, or its text. The name of a form
// row ("Layer 1, ") is hidden text in the label, so a label is read by its textContent.
const nameOf = `(e => (e.getAttribute('aria-label')
  || (e.getAttribute('aria-labelledby') || '').split(' ').map(i => (document.getElementById(i)?.textContent || '').replace(/\\s+/g, ' ')).join(' ').trim()
  || (e.labels && e.labels.length ? e.labels[0].textContent.replace(/\\s+/g, ' ') : '')
  || e.innerText || e.textContent || '').trim())`;
const roles = {
  button: 'button, a[role=button]', link: 'a[href]', option: '[role=option]', menuitem: '[role=menuitem]', tab: '[role=tab]',
  field: 'input, textarea, select, [role=combobox]', radio: 'label',
};

export function steps(app, page) {
  let marks = 0;
  const find = (role, name) => `Array.from(document.querySelectorAll(${JSON.stringify(roles[role] ?? role)})).filter(e => e.getClientRects().length > 0).find(e => { const n = ${nameOf}(e); return n === ${JSON.stringify(name)} || n.replace(/\\s*\\*$/, '') === ${JSON.stringify(name)}; })`;
  const s = {
    async open(path) {
      await page.evaluate('window.__old = true').catch(() => {});
      await page.send('Page.navigate', { url: app.url + path });
      await page.send('Page.bringToFront');
      await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
    },
    see: (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`),
    gone: (words) => page.wait(`!document.body.innerText.includes(${JSON.stringify(words)})`, `no text "${words}"`),
    where: () => page.evaluate('location.pathname + location.search'),
    has: (role, name) => page.evaluate(`!!(${find(role, name)})`),
    async mark(expression, what) {
      const id = String(++marks);
      await page.wait(`(() => { const e = ${expression}; if (!e) return false; e.setAttribute('data-step', '${id}'); return true; })()`, what);
      return `[data-step="${id}"]`;
    },
    async press(role, name) { await page.click(await s.mark(find(role, name), `the ${role} "${name}"`)); },
    async fill(name, value) { await page.text(await s.mark(find('field', name), `the field "${name}"`), value); },
    // Opens a select and presses the option whose text holds the words.
    async choose(name, words) {
      await s.press('field', name).catch(async () => { await s.press('button', name); });
      const marked = await s.mark(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.innerText.includes(${JSON.stringify(words)}))`, `the option "${words}"`);
      // By its own id: a long list draws only the options near the view and uses their elements again.
      const option = '#' + await page.evaluate(`CSS.escape(document.querySelector('${marked}').id)`);
      // A popup is placed after it opens and its list scrolls: press when the option stands still.
      await page.evaluate(`document.querySelector('${option}').scrollIntoView({ block: 'center' })`);
      await page.wait(`(() => { const y = document.querySelector('${option}').getBoundingClientRect().y; window.__still = window.__optionY === y ? (window.__still || 0) + 1 : 0; window.__optionY = y; return window.__still >= 5; })()`, 'the option to stand still');
      await page.click(option);
    },
    call: (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'step-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`),
    // A second session outside the browser: what another person does meanwhile.
    async other(role) {
      const signed = await fetch(`${app.url}/api/session`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: `${people[role]}@brygga.example`, password: `pulse-${role}-1` }) });
      assert.equal(signed.status, 200);
      const cookie = signed.headers.get('set-cookie').split(';')[0];
      return async (method, path, body) => {
        const r = await fetch(`${app.url}/api${path}`, { method, headers: { cookie, 'Content-Type': 'application/json', 'Idempotency-Key': `other-${Math.random()}` }, body: body === undefined ? undefined : JSON.stringify(body) });
        return { status: r.status, body: await r.json().catch(() => ({})) };
      };
    },
    async signIn(role) {
      await s.open('/sign-in');
      assert.equal((await s.call('POST', '/session', { email: `${people[role]}@brygga.example`, password: `pulse-${role}-1` })).status, 200);
    },
    // No console error and no failed request but the ones a case causes on purpose.
    clean(allow = /favicon|api\/session/) {
      const left = page.errors.filter((e) => !/favicon|api\/session/.test(JSON.stringify(e)) && !allow.test(JSON.stringify(e)));
      page.errors.length = 0;
      assert.deepEqual(left, []);
    },
  };
  return s;
}
