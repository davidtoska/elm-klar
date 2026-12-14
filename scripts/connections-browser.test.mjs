import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { browser } from './lib/browser.mjs';
import { startCalendar } from './lib/calendar.mjs';

test('connections: share consent and sender notification, Google simulator synchronization and deletion', { timeout: 120000 }, async t => {
 const directory=fs.mkdtempSync(path.join(os.tmpdir(),'klar-connections-browser-'));
 const server=await startCalendar({db:path.join(directory,'company.sqlite'),prefix:'/calendar-app'});
 let serverLog="";server.child.stderr.on("data",data=>{serverLog+=data;});t.after(()=>{if(serverLog)t.diagnostic(serverLog);});
 // The server is stopped even when the browser does not start (it would keep the test process alive).
 let b;
 t.after(async()=>{await b?.close();await server.close();assert.equal(path.dirname(directory),path.resolve(os.tmpdir()));assert.ok(path.basename(directory).startsWith('klar-connections-browser-'));fs.rmSync(directory,{recursive:true,force:true});});
 b=await browser();
 const base=server.url;
 await b.send('Page.addScriptToEvaluateOnNewDocument', {source: `
  window.__activeRequests=0;window.__networkChange=Date.now();
  const original=XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send=function(...args){
   window.__activeRequests++;window.__networkChange=Date.now();
   this.addEventListener('loadend',()=>{window.__activeRequests--;window.__networkChange=Date.now();},{once:true});
   return original.apply(this,args);
  };
 `});
 async function signIn(name,email,page='invitations') {await b.navigate(base+'#/'+page);await b.click('button',`${name} (${email})`);await b.wait('Array.from(document.querySelectorAll("a")).some(e=>e.getAttribute("href")==="#/workplace")');}
 async function settled(){await b.wait('!Array.from(document.querySelectorAll("button")).some(e=>e.getAttribute("aria-disabled")==="true" && e.textContent.includes("Sync now"))');}
 async function signOut(){await b.navigate(base+'#/workplace');await b.wait('Array.from(document.querySelectorAll("button")).some(e=>e.textContent.trim()==="Refresh data" && e.getAttribute("aria-disabled")!=="true")');await settled();await b.wait('window.__activeRequests===0 && Date.now()-window.__networkChange>200');await b.click('button','Sign out');await b.wait('document.body.textContent.includes("Ada Lovelace (ada@example.com)")');}
 // The inbox is fetched at sign-in and then only polled every 15 s: click "Refresh notifications" until the text shows.
 async function waitText(text){const deadline=Date.now()+30000;const test='document.body.textContent.includes('+JSON.stringify(text)+')';
  for(;;){try{await b.wait(test);return;}catch(error){if(Date.now()>deadline)throw error;await b.click('button','Refresh notifications');}}}
 async function google(){return b.evaluate("fetch('api/connections/google').then(r=>r.json())");}
 async function waitSaved(){await b.evaluate('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))');await b.wait('document.body.textContent.includes("Saved. Server data refreshed.")');await settled();}
 await signIn('Ada Lovelace','ada@example.com','');
 const cal=await b.evaluate("fetch('calendar/v3/calendars',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({summary:'Browser consent calendar'})}).then(r=>r.json())");
 await b.navigate(base+'?reload=1#/');
 await b.click('button[aria-label="Settings and sharing for Browser consent calendar"]');
 await b.click('#share-with');await b.text('#share-with-search','Bob');
 await b.wait('Array.from(document.querySelectorAll("[role=option]")).some(e=>e.textContent.includes("Bob Hansen"))');
 await b.key('ArrowDown');await b.key('Enter');await b.click('button','Share');
 await b.wait("fetch('api/collaboration').then(r=>r.json()).then(d=>d.shares.some(s=>s.status==='pending'))");
 await b.key('Escape');await signOut();
 await signIn('Bob Hansen','bob@example.com');
 await b.wait('document.body.textContent.includes("Browser consent calendar")');
 let denied=await b.evaluate(`fetch('calendar/v3/calendars/${encodeURIComponent(cal.id)}/events').then(r=>r.status)`);assert.equal(denied,404);
 await b.click('button','Accept calendar');await waitSaved();
 await b.wait('document.body.textContent.includes("accepted")');
 const accessible=await b.evaluate(`fetch('calendar/v3/calendars/${encodeURIComponent(cal.id)}/events').then(r=>r.status)`);assert.equal(accessible,200);
 await signOut();await signIn('Ada Lovelace','ada@example.com');
 await waitText("bob@example.com accepted your calendar invitation.");
 await b.click('button','Mark notifications read');await waitSaved();
 await b.wait('document.body.textContent.includes("Notifications · 0 unread")');
 await b.navigate(base+'#/import');
 await b.click('button','Connect demo Google account');await waitSaved();
 await b.wait('document.body.textContent.includes("Connected provider: dummy")');
 await b.click('button','Choose Google calendars');await b.click('button','Synchronize Demo Google calendar');await waitSaved();
 await b.wait('document.body.textContent.includes("Waiting for first sync") || document.body.textContent.includes("Last successful sync:")');
 await b.click('button','Sync now');await waitSaved();
 await b.wait("fetch('api/connections/google').then(r=>r.json()).then(d=>d.streams[0]?.lastSync>0)");
 let status=await google();const local=status.streams[0].localId;
 let events=await b.evaluate(`fetch('calendar/v3/calendars/${local}/events').then(r=>r.json())`);assert.equal(events.items.length,2);
 await b.click('button','Change remote event');await waitSaved();await b.click('button','Sync now');await waitSaved();
 await b.wait(`fetch('calendar/v3/calendars/${local}/events').then(r=>r.json()).then(d=>d.items.some(e=>e.summary.includes('revision 2')))`);
 await b.click('button','Delete remote event');await waitSaved();await b.click('button','Sync now');await waitSaved();
 await b.wait(`fetch('calendar/v3/calendars/${local}/events').then(r=>r.json()).then(d=>d.items.length===1)`);
 await b.click('button','Rate limit (429)');await waitSaved();await b.click('button','Sync now');await waitSaved();
 await b.wait('document.body.textContent.includes("HTTP 429")');
 status=await google();assert.equal(status.streams[0].failures,1);assert.ok(status.streams[0].nextSync>Date.now()/1000);
 await b.click('button','Disconnect and remove mirrors');await waitSaved();await b.wait('document.body.textContent.includes("Connect demo Google account")');
 if(process.env.KLAR_CONNECTIONS_SCREENSHOT){const screenshot=await b.send('Page.captureScreenshot',{format:'png'});fs.writeFileSync(process.env.KLAR_CONNECTIONS_SCREENSHOT,Buffer.from(screenshot.data,'base64'));}
 const unexpected=b.errors.filter(e=>!(e.text?.includes('401')&&e.url?.endsWith('/auth/me')) && !(e.text?.includes('404')&&e.url?.includes(encodeURIComponent(cal.id))));
 assert.deepEqual(unexpected,[],'no unexpected browser errors');
});




