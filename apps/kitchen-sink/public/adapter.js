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
const keyFor = (method, url, body) => {
  if (method !== 'POST' || !creates.has(url)) return null;
  const signature = url + '\n' + JSON.stringify(body);
  if (!attempts.has(signature)) attempts.set(signature, started + '-' + (++writes));
  return { signature, key: attempts.get(signature) };
};
application.ports.outgoing.subscribe(async ({ id, method, url, body }) => {
  if (method === 'CANCEL') { controllers.get(id)?.abort(); return; }
  const controller = new AbortController();
  controllers.set(id, controller);
  const attempt = keyFor(method, url, body);
  try {
    const headers = body === null ? {} : { 'Content-Type': 'application/json' };
    if (attempt) headers['Idempotency-Key'] = attempt.key;
    const response = await fetch(url, { method, signal: controller.signal, headers, body: method === 'GET' || body === null ? undefined : JSON.stringify(body) });
    if (attempt && response.status < 500) attempts.delete(attempt.signature);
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
