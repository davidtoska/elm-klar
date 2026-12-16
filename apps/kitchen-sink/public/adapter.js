/* Application boundary only: transport, cancellation and streamed JSON. No UI. */
const application = Elm.Main.init();
const controllers = new Map();
application.ports.copyToClipboard?.subscribe(text => navigator.clipboard?.writeText(text));
const reply = (id, ok, body, extra = {}) => application.ports.incoming.send({ id, ok, body, at: Date.now(), ...extra });
// Creates the server de-duplicates by Idempotency-Key. The same request sent again
// (a lost reply) reuses its key; a reply that reached the server (not a network
// failure, not a 5xx) ends the attempt, and the next request gets a new key.
const creates = new Set(['/api/customers', '/api/events']);
const started = Date.now();
let writes = 0;
const attempts = new Map();
// Every change carries an Idempotency-Key (the server requires one). A create that is
// sent again keeps its key; any other change gets a key of its own each time.
const keyFor = (method, url, body) => {
  if (method === 'GET') return null;
  if (method !== 'POST' || !creates.has(url)) return { signature: null, key: started + '-' + (++writes) };
  const signature = url + '\n' + JSON.stringify(body);
  if (!attempts.has(signature)) attempts.set(signature, started + '-' + (++writes));
  return { signature, key: attempts.get(signature) };
};
// The bench has no sign-in page: the page takes the bench user's session once, and again
// when the server says the session ended (401).
const signIn = () => fetch('/api/bench/session', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' });
let session = signIn();
const send = async (url, init) => {
  await session;
  let response = await fetch(url, init);
  if (response.status === 401) {
    session = signIn();
    await session;
    response = await fetch(url, init);
  }
  return response;
};
application.ports.outgoing.subscribe(async ({ id, method, url, body }) => {
  if (method === 'CANCEL') { controllers.get(id)?.abort(); return; }
  const controller = new AbortController();
  controllers.set(id, controller);
  const attempt = keyFor(method, url, body);
  try {
    const headers = body === null ? {} : { 'Content-Type': 'application/json' };
    if (attempt) headers['Idempotency-Key'] = attempt.key;
    const response = await send(url, { method, signal: controller.signal, headers, body: method === 'GET' || body === null ? undefined : JSON.stringify(body) });
    if (attempt?.signature && response.status < 500) attempts.delete(attempt.signature);
    if (response.ok && response.headers.get('Content-Type')?.includes('application/x-ndjson')) {
      const reader = response.body.getReader();
      const decoder = new TextDecoder();
      let pending = '';
      while (true) {
        const { value, done } = await reader.read();
        pending += decoder.decode(value, { stream: !done });
        const lines = pending.split('\n');
        pending = lines.pop();
        for (const line of lines) if (line.trim()) reply(id, true, JSON.parse(line));
        if (done) break;
      }
      if (pending.trim()) reply(id, true, JSON.parse(pending));
    } else {
      reply(id, response.ok, await response.json(), { status: response.status });
    }
  } catch (error) {
    if (error.name !== 'AbortError') reply(id, false, { error: String(error) }, { status: 0 });
  } finally {
    if (controllers.get(id) === controller) controllers.delete(id);
  }
});
