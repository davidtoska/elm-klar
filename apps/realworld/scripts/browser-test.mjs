import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';
import { startRealWorld } from '../../../scripts/lib/realworld.mjs';

const directory = fileURLToPath(new URL('../', import.meta.url));
const results = path.join(directory, 'test-results');
fs.mkdirSync(results, { recursive: true });
const database = path.join(results, `browser-${Date.now()}.sqlite`);
const app = await startRealWorld({ db: database });
const launchOpts = process.env.KLAR_BROWSER
  ? { headless: true, executablePath: process.env.KLAR_BROWSER }
  : { channel: process.env.PLAYWRIGHT_CHANNEL === 'chromium' ? undefined : (process.env.PLAYWRIGHT_CHANNEL || 'chrome'), headless: true };
const browser = await chromium.launch(launchOpts).catch(async error => { await app.close(); throw error; });
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
const page = await context.newPage();
page.setDefaultTimeout(10000);
const errors = [];
await page.addInitScript(() => {
  window.testEvents = [];
  for (const type of ['submit', 'click', 'focusin']) document.addEventListener(type, event => {
    window.testEvents.push({type, tag:event.target.tagName, id:event.target.id, text:event.target.textContent?.slice(0,60), form:event.target.closest('form')?.id});
    if(window.testEvents.length>80) window.testEvents.shift();
  },true);
});
page.on('pageerror', error => errors.push(String(error)));
// Failed HTTP requests are intentionally exercised; collect JavaScript errors separately.
page.on('console', message => { if (message.type() === 'error' && !message.text().includes('Failed to load resource')) errors.push(message.text()); });
const checks = [];
const check = async (name, test) => { await test(); checks.push(name); console.log('PASS', name); };
const text = () => page.locator('body').innerText();
const waitText = value => page.getByText(value, { exact: true }).first().waitFor();
const route = async hash => { await page.goto(app.url + '/' + hash); };
const button = name => page.getByRole('button', { name, exact: true });
const link = name => page.getByRole('link', { name, exact: true });
const heading = name => page.getByRole('heading', { name, level: 1, exact: true }).waitFor();
const field = name => page.getByRole('textbox', { name, exact: false });
const freshFeed = () => link('Read article →').first().waitFor();
const audit = async label => {
  const result = await page.evaluate(() => {
    const ids = [...document.querySelectorAll('[id]')].map(e => e.id);
    const missing = [];
    for (const e of document.querySelectorAll('[aria-labelledby],[aria-describedby],[aria-controls]')) {
      for (const key of ['aria-labelledby','aria-describedby','aria-controls']) {
        for (const id of (e.getAttribute(key) || '').split(/\s+/).filter(Boolean)) if (!document.getElementById(id)) missing.push(`${key}: ${id}`);
      }
    }
    return { duplicates: ids.filter((id,i) => ids.indexOf(id) !== i), missing, h1: document.querySelectorAll('h1').length, overflow: document.documentElement.scrollWidth > innerWidth + 1 };
  });
  assert.deepEqual(result, { duplicates: [], missing: [], h1: 1, overflow: false }, label);
};
let savedURL;
try {
  await check('Anonymous global feed, pagination and topic filtering', async () => {
    await route('#/'); await freshFeed(); assert.equal(await link('Read article →').count(), 6); await audit('home');
    await page.screenshot({ path: path.join(results, 'home-desktop.png') });
    await page.getByRole('button', { name: 'Next page', exact: true }).click(); await waitText('7–12 of 18 articles'); assert.match(page.url(), /page=2/);
    await link('design').click(); await waitText('#design'); await waitText('1–4 of 4 articles');
    await link('Clear topic').click(); await freshFeed();
    await link('Your feed').click(); await waitText('Join the conversation');
  });
  await check('Password-free identity selection and session restoration', async () => {
    await link('Try the demo').click(); await heading('Choose a demo identity');
    await button('Continue as alex').click(); await freshFeed(); assert.match(page.url(), /#\/feed/);
    await page.reload(); await freshFeed(); await link('Your profile').waitFor();
  });
  await check('Favorites and filtered profile favorites', async () => {
    await link('Explore').click(); await freshFeed();
    const favorite = page.getByRole('button', { name: 'Favorite Make space for the work', exact: true });
    await favorite.click(); await page.getByRole('button', { name: 'Unfavorite Make space for the work', exact: true }).waitFor();
    await link('Your profile').click(); await link('Favorites').click(); await freshFeed();
    await page.getByRole('button', { name: 'Unfavorite Make space for the work', exact: true }).click();
    await page.waitForFunction(() => !document.querySelector('[aria-label="Unfavorite Make space for the work"]'));
  });
  await check('Follow/unfollow changes the personal feed', async () => {
    await route('#/profile/sam'); await button('Follow sam').waitFor(); await button('Follow sam').click(); await button('Unfollow sam').waitFor();
    await button('Unfollow sam').click(); await button('Follow sam').waitFor(); await audit('profile');
  });
  await check('Editor validation and accessible field focus', async () => {
    await link('Write').click(); await heading('Write an article');
    assert.equal(await page.locator('[aria-invalid="true"]').count(), 0, 'untouched form should not start with errors');
    await button('Publish article').click(); await waitText('Required');
    assert.equal(await page.locator('input[aria-invalid="true"]').count(), 2);
    await audit('invalid editor');
  });
  await check('Markdown editing, preview and keyboard toolbar', async () => {
    await field('Title').fill('A working RealWorld article');
    await field('Description').fill('Built through the public Klar documentation.');
    const body = field('Article body'); await body.fill('A clear idea'); await body.press('ControlOrMeta+a'); await body.press('ControlOrMeta+b');
    assert.equal(await body.inputValue(), '**A clear idea**');
    await body.fill('## A clear idea\n\nKeep the **draft** intact.\n\n<script>alert("unsafe")</script>');
    await field('Tags').fill('realworld'); await field('Tags').press('Enter');
    await page.screenshot({ path: path.join(results, 'editor-desktop.png') });
    await audit('editor');
  });
  await check('LeaveGuard preserves draft on Stay and browser Back', async () => {
    await link('Explore').click(); await page.getByRole('dialog').waitFor(); await button('Stay').click();
    assert.equal(await field('Title').inputValue(), 'A working RealWorld article');
    await page.goBack(); await page.getByRole('dialog').waitFor(); await button('Stay').click(); await heading('Write an article');
    assert.equal(await field('Title').inputValue(), 'A working RealWorld article');
  });
  await check('Rejected publish keeps draft, retry publishes to SQLite', async () => {
    let intercepted = false;
    const reject = async route => {
      if (route.request().method() === 'POST' && !intercepted) { intercepted = true; await route.fulfill({ status: 503, contentType: 'application/json', body: JSON.stringify({ errors: { body: ['Temporary test failure.'] } }) }); } else await route.continue();
    };
    await page.route('**/api/articles', reject);
    await button('Publish article').click(); await waitText('Temporary test failure.');
    assert.equal(await field('Title').inputValue(), 'A working RealWorld article'); assert.match(await field('Article body').inputValue(), /Keep the \*\*draft\*\* intact/);
    await page.unroute('**/api/articles', reject); await button('Publish article').click(); await heading('A working RealWorld article'); await link('Edit article').waitFor(); savedURL = page.url();
    await audit('article'); assert.equal(await page.locator('script:not([src])').count(), 0, 'markdown must not add executable scripts');
    await page.reload(); await heading('A working RealWorld article'); await waitText('Built through the public Klar documentation.');
  });
  await check('Comment post, persisted body and delete confirmation focus', async () => {
    await field('Your comment').fill('A useful **comment**.'); await button('Post comment').click(); await waitText('Comment posted.');
    assert.equal(await field('Your comment').inputValue(), '');
    await button('Delete comment').click(); await page.getByRole('alertdialog').waitFor();
    // Escape belongs to the dialog once it has the focus: on a slow machine that is a moment after it shows.
    await page.waitForFunction(() => document.activeElement?.closest('[role="alertdialog"]')); await page.keyboard.press('Escape');
    await page.waitForFunction(() => document.activeElement.textContent.trim() === 'Delete comment');
    await button('Delete comment').click(); await page.getByRole('alertdialog').getByRole('button', {name:'Delete', exact:true}).click(); await waitText('Comment deleted.');
    await page.waitForFunction(() => document.activeElement.id === 'comments');
  });
  await check('Edit changes title and URL; profile updates map server field errors', async () => {
    await link('Edit article').click(); await heading('Edit article'); await field('Title').fill('An edited RealWorld article'); await button('Save article').click(); await heading('An edited RealWorld article'); assert.notEqual(page.url(), savedURL); savedURL = page.url();
    await link('Settings').click(); await field('Username').fill('morgan'); await button('Save settings').click(); await waitText('Already taken by another demo identity.');
    assert.equal(await field('Username').inputValue(), 'morgan');
    await field('Username').fill('alex'); await field('Bio').fill('A local demo profile, saved through Go.'); await button('Save settings').click(); await waitText('Saved.'); await page.reload(); await field('Bio').waitFor(); assert.equal(await field('Bio').inputValue(), 'A local demo profile, saved through Go.'); await audit('settings');
  });
  await check('Refresh retains content, focused controls and old-data recovery', async () => {
    await link('Explore').click(); await freshFeed();
    let release;
    const delayed = async route => { await new Promise(resolve => { release=resolve; }); await route.fulfill({status:503,contentType:'application/json',body:JSON.stringify({errors:{body:['Refresh test failure.']}})}); };
    await page.route('**/api/articles?**', delayed);
    const first = page.getByRole('button', { name: 'Favorite Make space for the work', exact:true });
    await first.focus(); await button('Refresh').click();
    await page.waitForFunction(() => document.querySelector('[aria-busy="true"]'));
    await page.waitForFunction(() => document.activeElement.id === 'page-data');
    assert.equal(await link('Read article →').count(), 6, 'refresh must keep rows');
    await first.focus(); const focused = await first.getAttribute('aria-label');
    while (!release) await new Promise(resolve=>setTimeout(resolve,10)); release(); await waitText('Old data');
    assert.equal(await page.evaluate(()=>document.activeElement.getAttribute('aria-label')), focused);
    await page.unroute('**/api/articles?**', delayed); await page.getByRole('button',{name:'Try again',exact:true}).click(); await freshFeed();
    await page.waitForFunction(() => !document.body.innerText.includes('Old data'));
    await page.waitForFunction(()=>document.activeElement.id === 'page-data'); await audit('retry');
  });
  await check('Out-of-order topic responses never replace the current topic', async () => {
    let release;
    const delayDesign = async route => { await new Promise(resolve=>{release=resolve;}); await route.continue(); };
    await page.route('**/api/articles?*tag=design*', delayDesign);
    await link('design').click(); await waitText('#design'); await link('engineering').click(); await waitText('#engineering'); await freshFeed();
    while (!release) await new Promise(resolve=>setTimeout(resolve,10)); release();
    await page.waitForTimeout(200); assert.match(page.url(), /tag=engineering/); assert.equal(await page.getByRole('heading',{name:'Make space for the work',exact:true}).count(),0);
    await page.unroute('**/api/articles?*tag=design*', delayDesign);
  });
  await check('1024 px, mobile, dark mode and all route structures', async () => {
    for (const width of [1024,390]) {
      await page.setViewportSize({width,height:1000});
      for (const hash of ['#/','#/profile/morgan','#/login','#/register','#/settings','#/editor']) {
        await route(hash); await page.locator('h1').waitFor(); await page.waitForTimeout(150); await audit(`${width} ${hash}`);
      }
      await page.screenshot({path:path.join(results,`editor-${width}.png`)});
    }
    await page.setViewportSize({width:1440,height:1000}); await route('#/'); await freshFeed(); await button('Toggle dark mode').click(); await page.waitForTimeout(300); await page.screenshot({path:path.join(results,'home-dark.png')}); await audit('dark');
  });
  await check('Registration, empty feed and permission-specific actions', async () => {
    await route('#/register'); await field('Username').fill('new-reader'); await button('Create demo identity').click(); await waitText('No articles here yet');
    await page.goto(savedURL); await heading('An edited RealWorld article'); assert.equal(await link('Edit article').count(),0); assert.equal(await button('Delete article').count(),0);
    await route('#/login'); await button('Continue as alex').click(); await freshFeed();
  });
  await check('Delete article and sign out', async () => {
    await page.goto(savedURL); await heading('An edited RealWorld article'); await button('Delete article').click(); await page.getByRole('alertdialog').getByRole('button',{name:'Delete',exact:true}).click(); await heading('A place to share what you know.'); await freshFeed();
    await link('Settings').click(); await button('Sign out').click(); await link('Try the demo').waitFor(); await page.reload(); await link('Try the demo').waitFor();
    await route('#/not-found'); await heading('Page not found'); await audit('not found');
  });
  await check('Initial request failure, recovery and missing article keep page structure', async () => {
    const fail = route => route.fulfill({status:503,contentType:'application/json',body:JSON.stringify({errors:{body:['Initial request test failure.']}})});
    await page.route('**/api/articles?**', fail); await route('#/'); await waitText('Initial request test failure.'); await audit('initial failure');
    await page.unroute('**/api/articles?**', fail); await button('Try again').click(); await freshFeed(); await page.waitForFunction(()=>document.activeElement.id==='page-data');
    await route('#/article/not-a-real-article'); await heading('Article'); await page.waitForFunction(()=>document.body.innerText.includes('Not found.')); await audit('missing article');
  });
  await check('A session reply after browser Back still updates the active identity', async () => {
    await route('#/'); await freshFeed(); await link('Try the demo').click(); await button('Continue as sam').waitFor();
    let release;
    const delay = async route => { await new Promise(resolve=>{release=resolve;}); await route.continue(); };
    await page.route('**/api/users/login', delay); await button('Continue as sam').click(); await waitText('Updating your demo session…'); await page.goBack();
    while(!release) await new Promise(resolve=>setTimeout(resolve,10)); release();
    await link('Your profile').waitFor(); await freshFeed(); assert.match(await text(), /sam/); await page.unroute('**/api/users/login', delay);
  });
  await check('Explicitly leaving an editor discards its unsaved draft', async () => {
    await link('Write').click(); await field('Title').fill('Discard this test draft'); await link('Explore').click(); await page.getByRole('dialog').waitFor(); await button('Leave').click(); await freshFeed();
    await link('Write').click(); await field('Title').waitFor(); assert.equal(await field('Title').inputValue(),'');
  });
  assert.deepEqual(errors, []);
  fs.writeFileSync(path.join(results, 'report.json'), JSON.stringify({checks, errors, database, passed:checks.length},null,2)+'\n');
  for (const name of ['failure.png','failure.txt','events.json']) fs.rmSync(path.join(results,name), {force:true});
  console.log(`${checks.length} browser workflows passed.`);
} catch(error) {
  fs.writeFileSync(path.join(results,'events.json'), JSON.stringify(await page.evaluate(()=>({events:window.testEvents, focus:document.activeElement.outerHTML, buttons:[...document.querySelectorAll('button')].map(e=>({text:e.textContent,type:e.type,form:e.form?.id}))})),null,2));
  await page.screenshot({ path:path.join(results,'failure.png'), fullPage:true }).catch(()=>{});
  fs.writeFileSync(path.join(results,'failure.txt'), await text().catch(()=>''));
  throw error;
} finally { await browser.close(); await app.close(); }
