import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, signIn, goto } from './server.mjs';
const server = await startApp();
const page = await browser({ waitMs: 20000 });
try {
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/issues/WEB-9');
  await page.wait('!!document.querySelector("#issue-status")', 'page');
  await new Promise(r => setTimeout(r, 1500));
  console.log(await page.evaluate(`JSON.stringify({ids: Array.from(document.querySelectorAll('#issue-thread [id]')).slice(0,40).map(e=>e.tagName+'#'+e.id), buttons: Array.from(document.querySelectorAll('#issue-thread button')).slice(0,12).map(b=>b.textContent.trim()+'|'+b.id), ta: Array.from(document.querySelectorAll('textarea')).map(t=>t.id), scrollW: document.documentElement.scrollWidth, links: Array.from(document.querySelectorAll('#issue-thread a')).slice(0,3).map(a=>a.getAttribute('href'))})`));
} finally { await page.close(); await server.close(); }
