// Pulse browser file, slice X13: the metric explorer and the dashboards. J17: payments p95 by service, saved to a
// dashboard, is there after a reload. Every kind of panel draws; one that fails leaves the others; the editor's order,
// width, name, undo and conflict; the way from a panel to its query and back; a star; and who may what.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const pathIs = (path) => page.wait(`location.pathname === ${JSON.stringify(path)}`, `the address ${path}`);
const pressIn = async (id, name) => page.click(await s.mark(`Array.from(document.querySelectorAll('[id="${id}"] label, label[for^="${id}"]')).find(e => e.innerText.trim() === ${JSON.stringify(name)}) || Array.from(document.querySelectorAll('label')).filter(e => e.getClientRects().length > 0 && e.control && e.control.name.startsWith(${JSON.stringify(id)})).find(e => e.innerText.trim() === ${JSON.stringify(name)})`, `"${name}" in ${id}`));
const boards = async () => (await s.call('GET', '/dashboards')).body.items;
const boardOf = async (title) => (await s.call('GET', `/dashboards/${(await boards()).find((d) => d.title === title).id}`)).body;
const panelTexts = () => page.evaluate(`Array.from(document.querySelectorAll('#panels > *')).map(e => e.innerText)`);
const settledPanels = (n) => page.wait(`document.querySelectorAll('#panels > *').length === ${n} && !document.querySelector('#panels [aria-busy=true]')`, `${n} panels with answers`);

test('J17 the explorer: payments p95 by service, saved to a dashboard, is there after a reload', { timeout: 150000 }, async () => {
  await s.signIn('lead');
  await s.open('/explore');
  await s.see('Latency p95 by service');
  await s.press('button', 'Add filter');
  await page.click(await s.mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-field"]\')', 'the field control'));
  await s.press('option', 'Team');
  const value = await s.mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-v0"]\')', 'the value control');
  if (!(await s.has('option', 'Payments'))) await page.click(value);
  await s.press('option', 'Payments');
  await s.press('button', 'Add');
  await page.wait(`new URLSearchParams(location.search).get('rule')?.includes('payments')`, 'the filter in the address');
  await page.wait(`document.querySelectorAll('#explore-chart th').length > 0 && !document.querySelector('#explore-chart').innerText.includes('Checkout')`, 'only the team\'s services');
  // the whole query is in the address: opened anew it is the same picture
  const address = await s.where();
  await s.open(address);
  await page.wait(`document.querySelector('#explore-chart')?.innerText.includes('Card acquirer') && !document.querySelector('#explore-chart').innerText.includes('Checkout')`, 'the same services after a reload');
  assert.equal(await s.where(), address);
  await checkPage(page, 'the explorer');
  await page.click('#save-panel');
  await s.see('Panel title');
  await s.choose('Dashboard', 'Payments');
  await s.fill('Panel title', 'Payments p95');
  await page.click('#panel-save');
  await s.see('Added Payments p95 to Payments.');
  const id = (await boards()).find((d) => d.title === 'Payments').id;
  await s.open(`/dashboards/${id}`);
  await settledPanels(5);
  assert.ok((await panelTexts())[4].includes('Payments p95'));
  assert.ok((await panelTexts())[4].includes('Card acquirer'));
  s.clean();
});

test('X13 every kind of panel draws under one range, and a panel that fails leaves the others', { timeout: 150000 }, async () => {
  await s.open('/dashboards');
  await s.press('link', 'Platform overview');
  await settledPanels(8);
  for (const text of await panelTexts()) assert.ok(!/could not|Try again|No services/.test(text), text);
  assert.ok(await page.evaluate(`document.querySelectorAll('#panels [role=meter]').length === 1 && document.querySelectorAll('#panels table').length >= 5`));
  await checkPage(page, 'a dashboard');
  await pressIn('range-preset', '24 h');
  await page.wait(`location.search === '?range=24h'`, 'the range in the address');
  await settledPanels(8);
  // The heat map query is refused by the network from now on.
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*metric=error_rate*groupBy=service*'] });
  await s.open('/dashboards/1?range=24h');
  await page.wait(`(document.querySelector('#panels > *:nth-child(8)')?.innerText || '').includes('Try again')`, 'the failure of one panel');
  await settledPanels(8);
  const texts = await panelTexts();
  assert.equal(texts.filter((t) => t.includes('Try again')).length, 1, 'only one panel fails');
  assert.ok(texts[4].includes('BankID gateway'));
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.click(await s.mark(`Array.from(document.querySelectorAll('#panels > *:nth-child(8) button')).find(b => b.innerText.trim() === 'Try again')`, 'Try again'));
  await page.wait(`!(document.querySelector('#panels > *:nth-child(8)').innerText).includes('Try again')`, 'the panel to come back');
  s.clean(/favicon|api\/session|ERR_|metrics\/query/);
});

test('X13 the editor: order, width, name, undo; a conflict; the query of a panel; a new dashboard and its end', { timeout: 200000 }, async () => {
  await s.open('/dashboards');
  await page.click('#new-dashboard');
  await s.fill('Title', 'Release night');
  await page.click('#dashboard-create');
  await page.wait('/^\\/dashboards\\/\\d+$/.test(location.pathname)', 'the new dashboard');
  const id = Number((await s.where()).split('/').pop());
  await s.see('No panels yet');
  const panel = (title) => ({ title, kind: 'line', metric: 'requests', agg: 'sum', scope: null, groupBy: 'team', span: 1 });
  for (const title of ['First', 'Second', 'Third']) assert.equal((await s.call('POST', `/dashboards/${id}/panels`, panel(title))).status, 201);
  await s.open(`/dashboards/${id}/edit`);
  await s.press('button', 'Move Third up');
  await page.click('#panel-order [aria-label="Remove First"], [aria-label="Remove First"]');
  await page.wait(`document.querySelectorAll('#panels > *').length === 2`, 'the panel to leave');
  await s.press('button', 'Undo: removed panel').catch(() => page.click('button[aria-label^="Undo"]'));
  await page.wait(`document.querySelectorAll('#panels > *').length === 3`, 'the panel back');
  const saved = (await boardOf('Release night')).panels;
  await page.text(`#panel-title-${saved[0].id}`, 'Opening');
  await pressIn(`panel-span-${saved[0].id}`, '3 col.');
  await checkPage(page, 'the dashboard editor');
  // Another person saves first: the choice stands above the list, and "Save mine" wins.
  const other = await s.other('admin');
  const now = (await other('GET', `/dashboards/${id}`)).body;
  assert.equal((await other('PUT', `/dashboards/${id}`, { title: 'Theirs', description: '', version: now.version, panels: now.panels })).status, 200);
  await page.click('#dashboard-save');
  await page.click('#dashboard-keep-mine');
  await pathIs(`/dashboards/${id}`);
  await settledPanels(3);
  const after = await boardOf('Release night');
  assert.deepEqual(after.panels.map((p) => [p.title, p.span]), [['Opening', 3], ['Third', 1], ['Second', 1]]);
  assert.deepEqual(after.panels.map((p) => p.id), [saved[0].id, saved[2].id, saved[1].id], 'the panels keep their ids');
  // From the panel to its query and back.
  await s.open(`/dashboards/${id}/edit`);
  await s.press('link', 'Edit query of Third');
  await pathIs('/explore');
  await s.see('Changing the panel "Third" on Release night.');
  await pressIn('explore-group', 'Tier');
  await page.wait(`location.search.includes('group=tier')`, 'the group in the address');
  await page.click('#update-panel');
  await pathIs(`/dashboards/${id}`);
  assert.equal((await boardOf('Release night')).panels[1].groupBy, 'tier');
  // Unsaved work asks; deleting does not.
  await s.open(`/dashboards/${id}/edit`);
  await page.text('#dashboard-title', 'Nobody');
  await page.click(await s.mark(`Array.from(document.querySelectorAll('nav a')).find(a => a.getAttribute('href') === '/dashboards')`, 'the menu'));
  await s.see('Leave without saving?');
  await page.key('Escape');
  await page.click('#dashboard-delete-open');
  await s.see('Delete Release night?');
  await page.click(await s.mark(`Array.from(document.querySelectorAll('[role=alertdialog] button, [role=dialog] button')).filter(b => b.getClientRects().length > 0).find(b => b.innerText.trim() === 'Delete')`, 'Delete'));
  await pathIs('/dashboards');
  assert.equal((await boards()).some((d) => d.id === id), false);
  s.clean(/favicon|api\/session|409/);
});

test('X13 a viewer stars and explores but does not save; another team\'s dashboard is not the engineer\'s to edit', { timeout: 150000 }, async () => {
  await s.signIn('viewer');
  await s.open('/dashboards');
  await s.press('button', 'Star Queues');
  await page.wait(`document.querySelector('[aria-label="Star Queues"]')?.getAttribute('aria-pressed') === 'true'`, 'the star');
  assert.equal(await page.evaluate(`!!document.querySelector('#new-dashboard')`), false);
  await s.open('/dashboards');
  await page.wait(`document.querySelectorAll('[aria-label^="Star "]').length === 7`, 'the cards');
  assert.equal(await page.evaluate(`document.querySelector('[aria-label^="Star "]').getAttribute('aria-label')`), 'Star Queues', 'the starred one is first');
  await s.press('link', 'Queues');
  await settledPanels(2);
  assert.equal(await page.evaluate(`!!document.querySelector('#dashboard-edit')`), false);
  await s.press('link', 'Open Saturation in the explorer');
  await pathIs('/explore');
  await s.see('Metric explorer');
  assert.equal(await page.evaluate(`!!document.querySelector('#save-panel')`), false);
  await s.open('/dashboards/1/edit');
  await s.see('dashboard.edit');
  await s.signIn('lead');
  const checkout = (await boards()).find((d) => d.title === 'Queues').id;
  await s.open(`/dashboards/${checkout}/edit`);
  await page.wait(`!!document.querySelector('#not-your-team')`, 'whose it is');
  assert.equal(await page.evaluate(`!!document.querySelector('#dashboard-save')`), false);
  s.clean();
});

test('pulse-f2-2, f2-3: on a phone the title of a panel has the width of its row; after Remove the focus is on the next row', { timeout: 120000 }, async () => {
  await s.signIn('admin');
  const id = (await boards()).find((d) => d.title === 'Payments').id;
  const focused = (what, text) => page.wait(`(${what})`, text);
  try {
    await page.setViewport(390, 844, { mobile: true });
    await s.open(`/dashboards/${id}/edit`);
    await page.wait('document.querySelectorAll("input[id^=panel-title-]").length > 2', 'the panels');
    const widths = await page.evaluate('Array.from(document.querySelectorAll("input[id^=panel-title-]")).map(e => Math.round(e.getBoundingClientRect().width))');
    assert.ok(widths.every((w) => w >= 180), `the titles are ${widths} px wide`);
    assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true);
  } finally {
    await page.setViewport(1280, 900);
  }
  const ids = () => page.evaluate('Array.from(document.querySelectorAll("input[id^=panel-title-]")).map(e => e.id)');
  const remove = async (i) => {
    await page.evaluate(`Array.from(document.querySelectorAll('main button[aria-label^="Remove "]'))[${i}].focus()`);
    await page.key('Enter');
  };
  let rows = await ids();
  await remove(0);
  await focused(`document.activeElement.id === "${rows[1]}"`, 'the title of the next panel');
  rows = await ids();
  await remove(rows.length - 1);
  await focused(`document.activeElement.id === "${rows[rows.length - 2]}"`, 'the title of the last panel left');
  for (let left = rows.length - 1; left > 0; left--) await remove(0).then(() => page.wait(`document.querySelectorAll("input[id^=panel-title-]").length === ${left - 1}`, 'the row to leave'));
  await focused('document.activeElement.id === "open-explorer"', 'the way to a new panel');
  s.clean();
});
