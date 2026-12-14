// Mounting only. Business state, transport and interaction are Elm and Go.
// The one port keeps the language, colour mode and density between visits (the text is
// what Klar's Settings.encodePreferences wrote). The seed makes Idempotency-Keys unique
// per page load.
(function () {
  var stored = {};
  try { stored = JSON.parse(localStorage.getItem('fleet.preferences') || '{}'); } catch (e) { stored = {}; }
  if (stored === null || typeof stored !== 'object') { stored = {}; }
  var seed;
  try { seed = crypto.randomUUID(); } catch (e) { seed = Math.random().toString(36).slice(2) + Date.now().toString(36); }
  stored.seed = seed;
  var app = Elm.Main.init({ flags: stored });
  app.ports.savePreferences.subscribe(function (json) {
    try { localStorage.setItem('fleet.preferences', json); } catch (e) { /* private mode */ }
  });
})();
