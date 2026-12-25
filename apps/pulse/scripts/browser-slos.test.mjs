// Pulse browser file, slice X12 (client): the SLO list with budgets and burn rates, one SLO with its meter and
// burn charts, and the modal that creates an SLO.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

async function signInAs(email, password) {
  await open('/sign-in');
  const result = await page.evaluate(`fetch('/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'x12-' + Math.random() }, body: ${JSON.stringify(JSON.stringify({ email, password }))} }).then(r => r.status)`);
  assert.equal(result, 200);
}

const fieldOf = async (label) => '#' + await page.evaluate(`CSS.escape(Array.from(document.querySelectorAll('label')).find(l => l.innerText.trim().startsWith(${JSON.stringify(label)})).htmlFor)`);

test('J17 SLOs: the list shows budgets and burn rates, a row opens its meter and charts, and a new SLO is created from the modal', { timeout: 150000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/slos');
  await see('Budget left');
  await page.wait('document.querySelectorAll("tbody tr").length > 3', 'the SLO rows');
  const bars = await page.evaluate('document.querySelectorAll("tbody [role=progressbar]").length');
  assert.ok(bars > 3, `a Progress per row, saw ${bars}`);
  const header = await page.evaluate('document.querySelector("thead").innerText');
  assert.match(header, /Burn 1 h/);
  assert.match(header, /Burn 6 h/);

  // The kind filter narrows the list to latency SLOs.
  assert.ok(await page.evaluate('(() => { const el = Array.from(document.querySelectorAll("main *")).filter(e => !e.closest("table") && e.children.length === 0 && e.textContent.trim() === "Latency")[0]; if (!el) return false; el.setAttribute("data-x12", "1"); return true; })()'), "the Latency option");
  await page.click('[data-x12="1"]');
  await page.wait('document.querySelectorAll("tbody tr").length > 0 && Array.from(document.querySelectorAll("tbody tr")).every(r => /latency/i.test(r.textContent))', 'only latency rows');

  // One SLO: tiles, the budget meter and the two charts.
  await page.click('tbody a');
  await page.wait('!!document.getElementById("slo-meter") && !!document.getElementById("slo-burn-down") && !!document.getElementById("slo-burn")', 'meter and charts');
  await see('Budget left');
  await see('Burn rate, 1 h');
  assert.ok((await page.evaluate('document.querySelector("#slo-meter [role=meter], [role=meter]") !== null')), 'the meter has role meter');

  // New SLO from the modal.
  await open('/slos');
  await page.click('#new-slo');
  await see('Target (%)');
  await page.text(await fieldOf('Name'), 'J17 checkout availability');
  await page.click(await fieldOf('Service'));
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.includes("Payments"))', 'the service options');
  // an SLO is its service's team's: the services of other teams are not offered (pulse-f2-1)
  assert.deepEqual(await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).map(o => o.innerText.trim())'), ['Card acquirer (card-acquirer)', 'Invoicing (invoicing)', 'Payments (payments)']);
  await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.includes("Payments")).click()');
  await page.click('#slo-save');
  await see('Created J17 checkout availability');
  await page.wait('Array.from(document.querySelectorAll("tbody tr")).some(r => r.textContent.includes("J17 checkout availability"))', 'the new row');
  assert.equal(page.errors.filter((e) => !/favicon|api\/session/.test(JSON.stringify(e))).length, 0);
});

test('J17b SLO: Create burn-rate alert opens the rule editor with the service and the burn-rate condition, and the service page has an SLOs tab', { timeout: 120000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/slos');
  await page.wait('document.querySelectorAll("tbody tr").length > 3', 'the SLO rows');
  await page.click('tbody a');
  await page.wait('!!document.getElementById("slo-alert")', 'the alert button');
  await page.click('#slo-alert');
  await page.wait('location.pathname === "/alert-rules/new" && /burn=1h/.test(location.search)', 'the rule editor');
  await see('SLO burn rate, 1 h');
  const text = await page.evaluate('document.body.innerText + " " + Array.from(document.querySelectorAll("input")).map(i => i.value).join(" ")');
  assert.match(text, /fast burn/, 'the name is filled');
  assert.match(text, /14\.4/, 'the threshold is filled');
  await open('/services/payments?tab=slos');
  await see('availability');
  await page.wait('!!document.getElementById("service-slos") && document.querySelector("#service-slos, [id=service-slos]").innerText.length > 0', 'the SLO list of the service');
  assert.equal(page.errors.filter((e) => !/favicon|api\/session/.test(JSON.stringify(e))).length, 0);
});
