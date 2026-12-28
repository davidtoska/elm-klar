// Dependency-free Chromium driver for regression tests. Uses a disposable profile,
// a loopback debugging port and real browser keyboard/mouse input.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { setTimeout as delay } from 'node:timers/promises';

// Profiles this helper left behind when Windows held their files past the cleanup
// (mkdtemp names: the prefix and six characters). Only ones untouched for an hour,
// so a browser of a test running beside this one keeps its profile. Best effort.
function sweepOldProfiles() {
  const directory = path.resolve(os.tmpdir());
  let names = [];
  try { names = fs.readdirSync(directory); } catch { return; }
  const hourAgo = Date.now() - 60 * 60 * 1000;
  for (const name of names) {
    if (!/^klar-browser-[A-Za-z0-9]{6}$/.test(name)) continue;
    const full = path.join(directory, name);
    try {
      if (fs.statSync(full).mtimeMs < hourAgo) fs.rmSync(full, { recursive: true, force: true });
    } catch {}
  }
}

// waitMs: how long wait, click, text and navigate look for their condition (default 12 s);
// a page that loads a large data set under a parallel test run needs more.
// commandMs: how long one DevTools command may take (default 15 s); the first navigation
// to an app with a large main.js can take longer under load, while the renderer parses it.
// language: navigator.language and Accept-Language of the page (default en-GB). Fixed on
// purpose: on a machine whose Windows region is Norway, a fresh headless profile switched
// navigator.language from en-GB to nb a few seconds after start in about 2 of 3 starts, so a
// page that takes its language from the browser turned Norwegian in the middle of a test.
//
// page.click(selector, text?, { hold, force }?): waits for the target, then for Elm's next render,
// scrolls it into view, presses its centre, releases, and waits a render again. A target that
// moves (the scroll makes a virtual list draw other rows, a drawer slides in) is found and
// measured again, at most five times, until it stands still. Of several matches the first in
// the topmost open dialog is meant, else the first that is not behind one. When something else lies on top of
// the centre (a toast, a dialog, a popup) it waits up to two seconds for it to go away and then
// throws an error that names it. `force: true` presses whatever lies there: only for a test OF
// the covering element (a press beside an open menu closes the menu). Pass `hold` (ms) to keep the
// button down that long between press and release, e.g. `page.click(sel, undefined,
// { hold: 120 })`: a component that installs its mouse-up listener after mousedown (Elm
// subscriptions, as TimeGrid's slot gesture does) needs it to see the release. It is not the
// default: a wait between press and release broke clicks whose mousedown redraws the page
// (run 40: Campus "switch demo user" and Pulse S8 failed with a two-frame wait).
export async function browser(options = {}) {
  const candidates = [process.env.KLAR_BROWSER,
    // Chrome before Edge: on 16 Dec headless Edge's launcher exited at once and left a real
    // Edge running without its debugging port (one orphan and a growing profile per test, 7 GB
    // in one run). Edge is used only where Chrome is not installed.
    'C:/Program Files/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
    '/usr/bin/chromium', '/usr/bin/chromium-browser', '/usr/bin/google-chrome',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'];
  const executables = candidates.filter(candidate => candidate && fs.existsSync(candidate));
  if (executables.length === 0) throw new Error('Install Chromium, Chrome or Edge, or set KLAR_BROWSER to its executable.');
  // A browser that will not start headless (seen with Edge in the middle of an update, which
  // exits at once) is passed over for the next one installed.
  let failure;
  for (const executable of executables) {
    try { return await launch(executable, options); }
    catch (error) {
      if (!/^Chromium did not start/.test(error.message)) throw error;
      if (process.env.KLAR_BROWSER_DEBUG) console.warn(`${executable}: ${error.message}`);
      failure = error;
    }
  }
  throw failure;
}

// Ends the processes whose command line names `profile` (a klar-browser-* folder this run
// made, so only browsers started for it). Windows only; never fails.
async function killProfileProcesses(profile) {
  const name = path.basename(profile).replace(/[^\w-]/g, '');
  if (!name.startsWith('klar-browser-')) return;
  const script = `Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*${name}*' -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }`;
  try {
    const killer = spawn('powershell', ['-NoProfile', '-NonInteractive', '-Command', script], { stdio: 'ignore', windowsHide: true });
    await Promise.race([once(killer, 'exit').catch(() => {}), delay(15000)]);
  } catch {}
}

// Runs in the page: the element a click means among the matches. What lies behind an open dialog
// takes no press, so with a form's "Cancel" and the "Cancel" of the question over it, the
// question's is meant: the first match in the topmost open dialog, else (a toast, the page) the
// first that is not inert.
function chooseInPage(all) {
  if (all.length < 2) return all[0];
  const top = [...document.querySelectorAll('[aria-modal="true"]')].filter(e => e.getClientRects().length > 0).at(-1);
  return (top && all.find(e => top.contains(e))) || all.find(e => !e.closest('[inert]')) || all[0];
}

// Runs in the page (its source is sent): scrolls `element` into view and says where to press.
// `scrolled`: this call moved it. `cover`: what would take the press instead, or null.
function aimInPage(element) {
  if (!element) return null;
  const before = element.getBoundingClientRect();
  element.scrollIntoView({ block: 'center', behavior: 'instant' });
  const rect = element.getBoundingClientRect();
  const x = rect.x + rect.width / 2;
  const y = rect.y + rect.height / 2;
  const say = e => {
    const text = (e.textContent || '').trim().replace(/\s+/g, ' ');
    const classes = (e.getAttribute('class') || '').trim();
    return '<' + e.tagName.toLowerCase() + (e.id ? ' id="' + e.id + '"' : '') + (classes ? ' class="' + classes + '"' : '') + '>'
      + (text ? ' "' + (text.length > 80 ? text.slice(0, 80) + '...' : text) + '"' : '');
  };
  const labels = e => [e.closest('label'), ...(e.labels || [])].filter(Boolean);
  const reaches = hit =>
    element.contains(hit)
    // a control and its label are one target, whichever of them is on top
    || labels(element).some(label => labels(hit).includes(label))
    // a native input drawn over its picture with opacity 0 (a file drop)
    || (hit.tagName === 'INPUT' && getComputedStyle(hit).opacity === '0' && hit.parentElement.contains(element))
    // the target lets presses through to what it stands in (a disabled button, the box of a checkbox)
    || (hit.contains(element) && getComputedStyle(element).pointerEvents === 'none');
  const hit = document.elementFromPoint(x, y);
  const cover = !hit ? 'nothing: its centre is outside the window' : reaches(hit) ? null : say(hit);
  return { x, y, width: rect.width, height: rect.height, cover, scrolled: before.x !== rect.x || before.y !== rect.y };
}

// Runs in the page: the texts of the data rows, or null while there is no settled table.
function rowsInPage(root) {
  const table = root && (root.matches('table') ? root : root.querySelector('table'));
  if (!table || table.getAttribute('aria-busy') === 'true') return null;
  // the row classes of src/Klar/Table/Body.elm
  if (table.querySelector('.klar-table__row--skeleton')) return null;
  const klar = table.classList.contains('klar-table__table');
  return [...table.querySelectorAll(':scope > tbody > tr')]
    .filter(row => !row.closest('[aria-hidden="true"]')
      && (!klar || row.matches('.klar-table__row:not(.klar-table__group-row, .klar-table__subtotal-row, .klar-table__row--failed)')))
    .map(row => row.innerText.replace(/\s+/g, ' ').trim());
}

async function launch(executable, { waitMs = 12000, commandMs = 15000, language = "en-GB" } = {}) {
  sweepOldProfiles();
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-browser-'));
  if (path.dirname(profile) !== path.resolve(os.tmpdir()) || !path.basename(profile).startsWith('klar-browser-')) {
    throw new Error('Refusing to clean up a browser profile outside the temporary directory.');
  }
  const child = spawn(executable, ['--headless=new', '--disable-gpu', '--no-first-run',
    '--disable-background-timer-throttling', '--disable-renderer-backgrounding',
    '--disable-backgrounding-occluded-windows',
    '--no-default-browser-check', `--lang=${language}`, `--accept-lang=${language}`, '--remote-debugging-address=127.0.0.1',
    '--remote-debugging-port=0', `--user-data-dir=${profile}`,
    // A desktop with a mouse everywhere: headless Chrome on a machine with no pointing
    // device (GitHub's Linux runners) reports `(hover: none)` like a touch screen, so
    // hover-only CSS never applied there. Touch tests still switch with
    // Emulation.setTouchEmulationEnabled.
    '--blink-settings=primaryHoverType=2,availableHoverTypes=2,primaryPointerType=4,availablePointerTypes=4',
    // Ubuntu 24.04 (GitHub's runners) forbids the unprivileged user namespaces that
    // Chromium's sandbox needs, so there it would exit at once.
    ...(process.platform === 'linux' && process.env.CI ? ['--no-sandbox'] : []),
    'about:blank'],
  { stdio: ['ignore', 'ignore', 'pipe'], windowsHide: true });
  // The last of Chromium's own error output, to explain a browser that does not start.
  let startupErrors = '';
  // (Without a session bus Chromium logs dbus failures on Linux: harmless, so left out.)
  child.stderr.on('data', data => {
    const lines = String(data).split('\n').filter(line => !line.includes('dbus/'));
    startupErrors = (startupErrors + lines.join('\n')).slice(-2000);
  });
  let socket;
  let browserSocketUrl;
  let closing;
  const running = () => child.exitCode === null && child.signalCode === null;
  // Asks Chromium to close itself (it then closes its profile files before it exits).
  async function closeGracefully() {
    if (!browserSocketUrl) return;
    try {
      const control = new WebSocket(browserSocketUrl);
      await Promise.race([once(control, 'open'), delay(2000).then(() => { throw new Error('no socket'); })]);
      control.send(JSON.stringify({ id: 1, method: 'Browser.close' }));
      await Promise.race([once(child, 'exit'), delay(5000)]);
      try { control.close(); } catch {}
    } catch {}
  }
  // Cleanup never fails a test: the browser is asked to close, then stopped (its whole
  // process tree on Windows, where the helper processes keep the profile open after the
  // main one exits), then the profile is removed with growing pauses (a
  // few seconds in all: under load Windows releases the files late). A profile that is still
  // locked after that is left, and the next run sweeps it away.
  function close() {
    closing ??= (async () => {
      // A launcher that exited by itself (headless Edge on 16 Dec) can leave the real browser
      // running on this profile, out of reach of taskkill /T: end every process that names it.
      if (!running() && process.platform === 'win32') await killProfileProcesses(profile);
      if (running()) await closeGracefully();
      try { socket?.close(); } catch {}
      if (running()) {
        const exited = once(child, 'exit');
        if (process.platform === 'win32' && child.pid) {
          // taskkill /T ends Chromium's renderer, GPU and utility processes too.
          const killer = spawn('taskkill', ['/PID', String(child.pid), '/T', '/F'], { stdio: 'ignore', windowsHide: true });
          await Promise.race([once(killer, 'exit').catch(() => {}), delay(5000)]);
        } else {
          child.kill();
        }
        await Promise.race([exited, delay(5000)]);
        if (running()) {
          try { child.kill('SIGKILL'); } catch {}
          await Promise.race([exited, delay(2000)]);
        }
      }
      // Chromium's helpers can hold profile files for a moment after the main process exits.
      // A profile still locked after about three seconds is left quietly: the next run's
      // sweep removes it (KLAR_BROWSER_DEBUG=1 prints why).
      let pause = 100;
      for (let attempt = 0; attempt < 6; attempt++) {
        try { fs.rmSync(profile, { recursive: true, force: true }); return; }
        catch (error) {
          if (attempt === 5) {
            if (process.env.KLAR_BROWSER_DEBUG) console.warn(`Left the browser profile ${profile}: ${error.code || error.message}`);
            return;
          }
          await delay(pause);
          pause = Math.min(pause * 2, 1600);
        }
      }
    })();
    return closing;
  }
  try {
    const activePort = path.join(profile, 'DevToolsActivePort');
    let port;
    // The first start on a fresh machine (a CI runner) can take well over ten seconds.
    const startDeadline = Date.now() + 30000;
    while (!port) {
      if (Date.now() > startDeadline || child.exitCode !== null) throw new Error('Chromium did not start.' + (startupErrors.trim() ? '\n' + startupErrors.trim() : ''));
      try {
        // On Windows the file may exist before Chromium releases its write lock.
        const lines = fs.readFileSync(activePort, 'utf8').split('\n');
        const candidate = Number(lines[0]);
        if (lines.length > 1 && Number.isInteger(candidate) && candidate > 0 && candidate <= 65535) port = candidate;
      } catch (error) {
        if (!['ENOENT', 'EBUSY', 'EPERM', 'EACCES'].includes(error.code)) throw error;
      }
      if (!port) await delay(50);
    }
    try { browserSocketUrl = (await (await fetch(`http://127.0.0.1:${port}/json/version`)).json()).webSocketDebuggerUrl; } catch {}
    const targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
    socket = new WebSocket(targets.find(target => target.type === 'page').webSocketDebuggerUrl);
    await once(socket, 'open');
    let serial = 0;
    const pending = new Map();
    const errors = [];
    socket.addEventListener('message', event => {
      const message = JSON.parse(event.data);
      if (message.method === 'Runtime.exceptionThrown') errors.push(message.params.exceptionDetails);
      if (message.method === 'Log.entryAdded' && message.params.entry.level === 'error') errors.push(message.params.entry);
      if (message.method === 'Runtime.consoleAPICalled' && message.params.type === 'error') errors.push(message.params.args);
      const item = pending.get(message.id);
      if (item) {
        pending.delete(message.id);
        clearTimeout(item.timer);
        if (message.error) item.reject(new Error(JSON.stringify(message.error)));
        else item.resolve(message.result);
      }
    });
    function send(method, params = {}, timeoutMs = commandMs) {
      return new Promise((resolve, reject) => {
        const id = ++serial;
        const timer = setTimeout(() => { pending.delete(id); reject(new Error(`Timed out: ${method}`)); }, timeoutMs);
        pending.set(id, { resolve, reject, timer });
        socket.send(JSON.stringify({ id, method, params }));
      });
    }
    async function evaluate(expression, timeoutMs = commandMs) {
      const result = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true }, timeoutMs);
      if (result.exceptionDetails) throw new Error(JSON.stringify(result.exceptionDetails));
      return result.result.value;
    }
    // A poll whose reply was lost to a navigation (context destroyed, or no reply at all)
    // is not a failed wait: the next poll runs in the new document.
    const lostToNavigation = error => /Timed out: Runtime\.evaluate|Execution context was destroyed|Cannot find context|Inspected target navigated|Target closed/i.test(error.message);
    // Returns the value the expression had when it held, so a caller never reads it a second time.
    async function wait(expression, description = expression) {
      const deadline = Date.now() + waitMs;
      const pollMs = Math.min(commandMs, Math.max(1500, Math.floor(waitMs / 4)));
      let lost = 0;
      while (Date.now() < deadline) {
        let done;
        try {
          done = await evaluate(expression, Math.max(500, Math.min(pollMs, deadline - Date.now())));
        } catch (error) {
          if (!lostToNavigation(error) || ++lost > 3) throw error;
          await delay(100);
          continue;
        }
        if (done) return done;
        await delay(30);
      }
      const state = await evaluate('({ focus: document.activeElement?.tagName + "#" + document.activeElement?.id, text: document.body.innerText.slice(-2500) })');
      throw new Error(`Timed out waiting for ${description}\n${JSON.stringify(state, null, 2)}`);
    }
    // Elm renders on requestAnimationFrame: wait two frames so reads after an input see
    // the next render. Capped, because a headless page may suspend rAF entirely; false when the
    // frames did not come in that time.
    async function nextFrames() {
      return Promise.race([evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))').then(() => true, () => false), delay(250).then(() => false)]);
    }
    async function click(selector, text, { hold, force = false } = {}) {
      const matches = `Array.from(document.querySelectorAll(${JSON.stringify(selector)}))`
        + (text === undefined ? '' : `.filter(e => e.textContent.trim() === ${JSON.stringify(text)})`);
      const target = `(${chooseInPage})(${matches})`;
      const name = `${selector} ${text || ''}`.trim();
      const present = () => wait(`!!(${target})`, name);
      const lostIsNull = error => { if (lostToNavigation(error)) return null; throw error; };
      const measure = expression => evaluate(expression).catch(lostIsNull);
      const same = (a, b) => ['x', 'y', 'width', 'height'].every(key => Math.abs(a[key] - b[key]) < 0.5);
      await present();
      let last = await measure(`(e => { if (!e) return null; const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2, width: r.width, height: r.height }; })(${target})`);
      // Measure after Elm's next render: typing just before may move the target (a field
      // problem that goes away), and a person cannot click within that frame either. When a busy
      // machine drew nothing in between, two equal measurements do not say that it stands still.
      let drawn = await nextFrames();
      const giveUp = Date.now() + waitMs;
      let coveredUntil;
      let spot;
      for (let moves = 0; ;) {
        spot = await measure(`(${aimInPage})(${target})`);
        if (!spot) {
          // drawn away while it was being measured
          if (Date.now() > giveUp) throw new Error(`click: ${name} goes away again and again`);
          await present();
          last = null;
          continue;
        }
        const still = drawn && !spot.scrolled && last && same(spot, last);
        if (still || moves >= 5) {
          if (!spot.cover || force) break;
          coveredUntil ??= Date.now() + 2000;
          if (Date.now() > coveredUntil) {
            throw new Error(`click: ${name} is covered, so a press on it would land on ${spot.cover}. Close or wait for what covers it, or pass { force: true } when the press is meant for that.`);
          }
          moves = 0;
        } else moves++;
        last = spot;
        drawn = await nextFrames();
      }
      const position = { x: spot.x, y: spot.y };
      await send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
      // `hold` ms between press and release, so Elm has rendered and installed any listener
      // it adds on mousedown (a TimeGrid slot gesture) before the mouse comes up.
      if (hold > 0) await delay(hold);
      await send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
      await nextFrames();
    }
    async function key(key, modifiers = 0) {
      const codes = { Enter: 13, Tab: 9, Escape: 27, ArrowDown: 40, ArrowUp: 38, ArrowLeft: 37, ArrowRight: 39, Home: 36, End: 35, PageUp: 33, PageDown: 34,
        Backspace: 8, Delete: 46, ' ': 32, a: 65,
        // With its code, Chromium answers Shift+F10 (`key('F10', 8)`) and the menu key with a
        // real `contextmenu` event on the focused element, as for a person (F10 and ContextMenu must go as raw keys).
        ContextMenu: 93, F1: 112, F2: 113, F3: 114, F4: 115, F5: 116, F6: 117, F7: 118, F8: 119, F9: 120, F10: 121, F11: 122, F12: 123 };
      await send('Input.dispatchKeyEvent', { type: key === 'F10' || key === 'ContextMenu' ? 'rawKeyDown' : 'keyDown', key, modifiers, windowsVirtualKeyCode: codes[key] || 0,
        ...(key === 'Enter' ? { text: '\r', unmodifiedText: '\r' } : {}),
        // A synthetic Ctrl/Cmd+A does not select the text of an input unless the event names
        // the editing command (a person's Select all works without it).
        ...(key === 'a' && (modifiers & 6) ? { commands: ['selectAll'] } : {}) });
      await send('Input.dispatchKeyEvent', { type: 'keyUp', key, modifiers, windowsVirtualKeyCode: codes[key] || 0 });
      await nextFrames();
    }
    await send('Runtime.enable');
    await send('Log.enable');
    await send('Page.enable');
    await send('Emulation.setFocusEmulationEnabled', { enabled: true });
    // The session's own viewport. Never Emulation.clearDeviceMetricsOverride: headless Chrome
    // then falls back to its window, which is about 500 px wide, not this size.
    const defaultViewport = { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false };
    await send('Emulation.setDeviceMetricsOverride', defaultViewport);
    const { userAgent } = await send('Browser.getVersion');
    await send('Network.setUserAgentOverride', { userAgent, acceptLanguage: language });
    return { close, send, evaluate, wait, click, key, errors,
      async text(selector, value) {
        await click(selector);
        await key('a', process.platform === 'darwin' ? 4 : 2);
        await send('Input.insertText', { text: value });
        await nextFrames();
      },
      /**
       * The texts of the data rows of a Klar table, once it has settled: it waits until the first
       * element matching `selector` (the table, or anything around it) is not loading or
       * refreshing and shows at least `atLeast` data rows, and returns each row's text with its
       * cells one space apart. Group, subtotal, detail, empty and spacer rows are never counted,
       * which `tbody tr` does, nor is the row of a block that could not be loaded (the rows
       * around it are). While a skeleton row is drawn the table is still loading. A table that
       * scrolls has only the rows it draws.
       * `{ atLeast: 0 }` also settles on an empty table. A plain table counts its body rows.
       */
      async rows(selector = 'table', { atLeast = 1 } = {}) {
        const read = `(${rowsInPage})(document.querySelector(${JSON.stringify(selector)}))`;
        // The rows of the very reading that met the condition: the table may refresh right after it.
        return wait(`(rows => rows && rows.length >= ${Number(atLeast)} ? rows : null)(${read})`, `${atLeast} data row(s) in ${selector}`);
      },
      /**
       * Gives files to the first element matching `selector` (an `<input type="file">`), as if
       * the user had chosen them in the picker; the page gets `input` and `change` events.
       * `files` are absolute paths on the machine that runs the browser.
       */
      async setFileInputFiles(selector, files) {
        await wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
        const { root } = await send('DOM.getDocument', { depth: 0 });
        const { nodeId } = await send('DOM.querySelector', { nodeId: root.nodeId, selector });
        if (!nodeId) throw new Error(`No element matches ${selector}`);
        await send('DOM.setFileInputFiles', { files: files.map(file => path.resolve(file)), nodeId });
        await nextFrames();
      },
      /**
       * Goes offline (`offline = true`) or back online: the page's requests then fail like
       * a lost connection, and `navigator.onLine` and the `offline`/`online` events follow.
       */
      async setOffline(offline = true) {
        await send('Network.enable');
        await send('Network.emulateNetworkConditions', { offline, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
        await nextFrames();
      },
      /**
       * Sizes the page's viewport (a phone: `setViewport(390, 844, { mobile: true })`);
       * `mobile` also turns on touch-style viewport rules. Undo with `resetViewport()`.
       */
      async setViewport(width, height, { mobile = false } = {}) {
        await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile });
        await nextFrames();
      },
      /**
       * Puts the viewport back to the session's 1024 x 768 after `setViewport`. Use this in
       * a `finally`, not `Emulation.clearDeviceMetricsOverride`, which leaves headless Chrome
       * at its own window of about 500 px.
       */
      async resetViewport() {
        await send('Emulation.setDeviceMetricsOverride', defaultViewport);
        await nextFrames();
      },
      /**
       * Emulates a CSS media type (`'print'`, or `''` for the normal screen) so
       * `@media print` rules apply and can be measured without a print dialog.
       */
      async emulateMedia(media = 'print') {
        await send('Emulation.setEmulatedMedia', { media });
        await nextFrames();
      },
      /**
       * Pastes `text` into the focused element: a cancelable `paste` event with the text as
       * `clipboardData` first (so a page that handles paste sees it), and the text is
       * inserted as typed input only when the page did not cancel the event.
       */
      async paste(text) {
        const handled = await evaluate(`(() => {
          const data = new DataTransfer();
          data.setData('text/plain', ${JSON.stringify(text)});
          const event = new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true });
          (document.activeElement || document.body).dispatchEvent(event);
          return event.defaultPrevented;
        })()`);
        if (!handled) await send('Input.insertText', { text });
        await nextFrames();
      },
      /**
       * Opens `url` and waits until the page has loaded at it. An app may rewrite its own
       * address once it starts (a list that writes its query: `/journal` becomes
       * `/journal?size=25`), so by default only the path must match; `{ exact: true }`
       * waits for the whole address, and `{ until }` for a page expression instead.
       * A URL with a fragment (`#/orders`) settles when the page's fragment is that fragment or
       * continues it (`#/orders?size=25`), also when only the fragment changed and no new
       * document loaded, so an app that rewrites its fragment query at once does not hang it.
       * When only the fragment changes, it also waits for the page's `hashchange` and two
       * frames, so a fragment that already continued the target (`#/orders?size=25` to
       * `#/orders`) never settles on the screen from before.
       */
      async navigate(url, { exact = false, until } = {}) {
        const target = new URL(url);
        const fragment = !until && !exact && target.hash.length > 1 ? target.hash : null;
        // A mark on the page being left, so a looser match never passes on the old document.
        // In the same document a new fragment must first be seen (`__klarHash` turns true on
        // `hashchange`); a new document has no mark, the same fragment changes nothing.
        await evaluate(`(() => {
          window.__klarLeaving = true;
          const sameDocument = location.href.split('#')[0] === ${JSON.stringify(target.href.split('#')[0])};
          if (sameDocument && location.hash !== ${JSON.stringify(target.hash)}) {
            window.__klarHash = false;
            addEventListener('hashchange', () => { window.__klarHash = true; }, { once: true });
          } else {
            delete window.__klarHash;
          }
        })()`).catch(() => {});
        await send('Page.navigate', { url });
        await send('Page.bringToFront');
        const at = until ? `(${until})`
          : fragment ? `(location.origin + location.pathname === ${JSON.stringify(target.origin + target.pathname)} && (location.hash === ${JSON.stringify(fragment)} || /^[?\\/]/.test(location.hash.slice(${fragment.length})) && location.hash.startsWith(${JSON.stringify(fragment)})))`
          : exact ? `location.href === ${JSON.stringify(target.href)}`
          : `location.origin + location.pathname === ${JSON.stringify(target.origin + target.pathname)}`;
        // A fragment change in the same document keeps `__klarLeaving`; `__klarHash` decides there.
        const left = fragment ? 'window.__klarHash !== false' : `(window.__klarLeaving !== true || location.href === ${JSON.stringify(target.href)})`;
        await wait(`${left} && ${at} && document.readyState === "complete"`);
        // the app's `onUrlChange` and its render run after the fragment changed
        if (fragment) await nextFrames();
      },
    };
  } catch (error) { await close(); throw error; }
}

/**
 * The page check every app's browser test runs on each page it opens: `page` is the session
 * `browser()` returns. It reads the page as it is now and throws one Error that lists ALL
 * problems (so a run shows everything to fix at once); it returns nothing when the page is sound.
 * `label` names the page in the message (default: the page's path).
 *
 * - exactly one `h1` and exactly one `main`;
 * - no failure text: the page text holds neither "went wrong" nor "could not be loaded"
 *   (the wording of Klar's failed `RemoteView` and of the apps' own error pages);
 * - every visible button, link with an href, input (not hidden), select and textarea has an
 *   accessible name (aria-label, aria-labelledby, title, a label or text), and every `img` an
 *   `alt` attribute. What is inside `aria-hidden="true"` is skipped: assistive technology never
 *   meets it (the openers of a Tree, whose rows are opened with the arrow keys). A placeholder is
 *   not a name: it goes away with the first character typed, and not every screen reader says it.
 *   Give the field a `label` (`labelHidden` when nothing must be seen);
 * - no text that is cut where a part of it misleads: the labels of a `SegmentedControl`, and
 *   the amounts of a table (right-aligned cells, footer, group and subtotal sums). Cut text
 *   anywhere else is common and has its tooltip;
 * - no `id` used twice (an empty `id=""` is no id);
 * - no sideways scroll (`scrollWidth` at most 1 px over `clientWidth`) at the session's viewport.
 */
export async function checkPage(page, label) {
  const { path: where, problems } = await page.evaluate(`(() => {
    const out = [];
    const body = document.body.innerText;
    if (document.querySelectorAll('h1').length !== 1) out.push('not exactly one h1');
    if (document.querySelectorAll('main').length !== 1) out.push('not exactly one main');
    if (body.includes('went wrong') || body.includes('could not be loaded')) out.push('a failure is shown');
    const named = (e) => (e.getAttribute('aria-label') || e.getAttribute('aria-labelledby') || e.getAttribute('title') || (e.labels && e.labels.length) || e.textContent || '').toString().trim() !== '';
    document.querySelectorAll('button, a[href], input:not([type=hidden]), select, textarea').forEach((e) => {
      if (!e.closest('[aria-hidden="true"]') && e.offsetParent !== null && !named(e)) out.push('unnamed ' + e.tagName.toLowerCase() + (e.id ? '#' + e.id : ''));
    });
    document.querySelectorAll('img').forEach((e) => { if (!e.hasAttribute('alt')) out.push('img without alt: ' + (e.getAttribute('src') || '')); });
    const short = (e) => { const t = (e.textContent || '').replace(/\\s+/g, ' ').trim(); return '"' + (t.length > 60 ? t.slice(0, 60) + '...' : t) + '"'; };
    // Wider than its box, and seen: a box of a pixel or less is text for screen readers only. One
    // pixel over is the rounding of the two widths, not a cut.
    const wide = (e) => e.offsetParent !== null && e.clientWidth > 1 && e.scrollWidth - e.clientWidth > 1 && !e.closest('[aria-hidden="true"]');
    const cutShort = (e) => { const s = getComputedStyle(e); return s.textOverflow === 'ellipsis' && s.overflowX !== 'visible' && wide(e); };
    // The sum of a group in a virtual table goes over two lines and is cut below the second.
    const cutLow = (e) => e.matches('.klar-table__aggregate') && getComputedStyle(e).webkitLineClamp !== 'none' && e.offsetParent !== null && e.scrollHeight - e.clientHeight > 1 && !e.closest('[aria-hidden="true"]');
    const cut = new Set();
    // A segment has no ellipsis of its own: its words run out over the next segment.
    document.querySelectorAll('.klar-segmented__content').forEach((e) => {
      if (wide(e) || [...e.querySelectorAll('.klar-segmented__label')].some(wide)) cut.add('text cut in a segment: ' + short(e));
    });
    document.querySelectorAll('.klar-table__body .klar-table__td--right, .klar-table__foot .klar-table__td, .klar-table__group-aggregate').forEach((e) => {
      const at = [e, ...e.querySelectorAll('*')].find((part) => cutShort(part) || cutLow(part));
      if (at) cut.add('text cut in ' + (e.closest('.klar-table__foot') ? 'a table footer' : e.closest('.klar-table__group-row, .klar-table__subtotal-row') ? 'a group sum' : 'a right-aligned cell') + ': ' + short(at));
    });
    out.push(...cut);
    const ids = {};
    document.querySelectorAll('[id]:not([id=""])').forEach((e) => { ids[e.id] = (ids[e.id] || 0) + 1; });
    Object.keys(ids).forEach((k) => { if (ids[k] > 1) out.push('id used twice: ' + k); });
    if (document.documentElement.scrollWidth - document.documentElement.clientWidth > 1) out.push('scrolls sideways');
    return { path: location.pathname + location.search, problems: out };
  })()`);
  if (problems.length > 0) {
    throw new Error(`Page check of ${label ?? where} found ${problems.length} problem(s):\n- ${problems.join('\n- ')}`);
  }
}
