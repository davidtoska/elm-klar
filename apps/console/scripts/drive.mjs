// The steps the browser files share when they work through several pages as several people: a fresh
// load, a sign-in, a real click on an id, a button or a row, and the text of the page's content.
// (`page` and `app` come after `before`, so they are asked for each time.)
import { api, frames, signIn } from './server.mjs';

export const PEOPLE = {
  astrid: { email: 'astrid@fjordbase.example', password: 'console-admin-1', name: 'Astrid Lund' },
  ingrid: { email: 'ingrid@fjordbase.example', password: 'console-support-1', name: 'Ingrid Solberg' },
  jonas: { email: 'jonas@fjordbase.example', password: 'console-billing-1', name: 'Jonas Berg' },
  kari: { email: 'kari@nordlys.example', password: 'console-owner-1', name: 'Kari Nordmann' },
  emma: { email: 'emma@nordlys.example', password: 'console-member-1', name: 'Emma Dahl' },
};

export function driver(at) {
  const self = {
    // A full load, as after typing the address.
    async open(path) {
      const { page, app } = at();
      await page.evaluate('window.__old = true').catch(() => {});
      await page.send('Page.navigate', { url: app.url + path });
      await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path}`);
      await self.quiet();
    },
    // The same page load goes on: the app's own navigation (the address changes, the program stays).
    async visit(path) {
      const { page } = at();
      await page.evaluate(`(() => { history.pushState(null, '', ${JSON.stringify(path)}); dispatchEvent(new PopStateEvent('popstate')); })()`);
      await self.quiet();
    },
    async quiet() {
      const { page } = at();
      await frames(page);
      await page.wait(`!document.querySelector('main [aria-busy="true"]')`, 'loading to end');
      await frames(page);
    },
    async as(who) {
      const { page, app } = at();
      await page.send('Network.clearBrowserCookies');
      await page.evaluate('window.__old = true').catch(() => {});
      await page.send('Page.navigate', { url: app.url + '/' });
      await page.wait(`!window.__old && !!document.querySelector('#sign-in')`, 'the sign-in card');
      await signIn(page, app.url, PEOPLE[who]);
      await page.wait(`document.body.innerText.includes(${JSON.stringify(PEOPLE[who].name)}) && !document.querySelector('#sign-in')`, `the shell of ${who}`);
      await self.quiet();
    },
    async clickOn(target, what) {
      const { page } = at();
      await page.wait(`(e => !!e && !e.disabled)(${target})`, what);
      await frames(page);
      const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({ block: 'center' });
        const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
      await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
      await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
      await frames(page);
    },
    id: (id) => self.clickOn(`document.getElementById(${JSON.stringify(id)})`, `#${id}`),
    // A visible button, link or menu item with this text (in the open dialog when there is one).
    press: (text) => self.clickOn(`(() => { const open = Array.from(document.querySelectorAll('[role=dialog],[role=alertdialog]')).filter(d => d.getBoundingClientRect().width > 0).pop();
      return Array.from((open || document).querySelectorAll('button,a,[role=menuitem],[role=radio],label')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.trim().startsWith(${JSON.stringify(text)})); })()`, `a button ${text}`),
    async main() { return at().page.evaluate(`document.querySelector('main').innerText`); },
    async dialog() {
      const { page } = at();
      const open = `Array.from(document.querySelectorAll('[role=dialog],[role=alertdialog]')).filter(d => d.getBoundingClientRect().width > 0).pop()`;
      await page.wait(`!!${open}`, 'a dialog');
      await frames(page);
      return page.evaluate(`${open}.innerText`);
    },
    async noDialog() {
      await at().page.wait(`!Array.from(document.querySelectorAll('[role=dialog],[role=alertdialog]')).some(d => d.getBoundingClientRect().width > 0)`, 'the dialog closed');
    },
    api: (cookie, method, path, body) => api(at().app.url, cookie, method, path, body),
  };
  return self;
}
