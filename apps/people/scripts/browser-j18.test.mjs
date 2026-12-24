import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// J18 Year end (S12): on 2 January 2027 the carried days of the person in London expire on 31 March;
// the person in Oslo's carried days have no expiry. The ledger sum equals the card.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };

before(async () => {
  server = await startApp({ args: ['--clock', '2027-01-02T09:00:00+01:00'] });
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function card(cookie, id) {
  const balances = (await api(server.url, cookie, 'GET', `/api/employees/${id}/leave-balances?year=2027`)).body.items.find(c => c.type === 'vacation');
  const ledger = (await api(server.url, cookie, 'GET', `/api/leave/ledger?employee=${id}&year=2027`)).body.items.filter(l => l.type === 'vacation');
  return { balances, ledgerSum: ledger.reduce((sum, l) => sum + l.amountC, 0), ledger };
}

test('J18 Year end: carried days expire on 31 March in London and never in Oslo, and the ledger sums to the card', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const london = await card(cookie, 8);
  const oslo = await card(cookie, 20);
  assert.ok(london.balances.carriedC > 0, 'carried days in London: ' + JSON.stringify(london.balances));
  assert.equal(london.balances.carryExpiry, '03-31');
  assert.ok(oslo.balances.carriedC > 0, 'carried days in Oslo: ' + JSON.stringify(oslo.balances));
  assert.equal(oslo.balances.carryExpiry, '');
  assert.equal(london.ledgerSum, london.balances.balanceC, 'the ledger sums to the card in London');
  assert.equal(oslo.ledgerSum, oslo.balances.balanceC, 'the ledger sums to the card in Oslo');

  await signIn(page, server.url, hr, 'Home');
  await page.navigate(`${server.url}/people/8/leave`);
  await see(page, 'expires 31 March');
  assert.deepEqual(await checkPage(page), []);
  await page.navigate(`${server.url}/people/20/leave`);
  await page.wait('document.body.innerText.includes("Vacation")', 'the vacation card');
  assert.equal(await page.evaluate('document.body.innerText.includes("expires")'), false, 'no expiry for Oslo');
  assert.deepEqual(problems(page, /status of (401|409|422)|[/]api[/]/), []);
});
