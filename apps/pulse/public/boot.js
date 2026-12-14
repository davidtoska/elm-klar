// Mounting only (COMMON 1.14). The flags are { seed, language, preferences }: the seed makes
// Idempotency-Keys unique per page load, the language is the browser's, and preferences is the
// text Klar's Settings.encodePreferences wrote last time (or null). The two ports are
// subscribed when the Elm program has them (slice S4 adds them).
(function () {
  var stored = null;
  try { stored = localStorage.getItem('pulse.preferences'); } catch (e) { stored = null; }
  var seed;
  try { seed = crypto.randomUUID(); } catch (e) { seed = Math.random().toString(36).slice(2) + Date.now().toString(36); }
  var app = Elm.Main.init({ flags: { seed: seed, language: navigator.language || 'en', preferences: stored } });
  if (app.ports && app.ports.savePreferences) {
    app.ports.savePreferences.subscribe(function (text) {
      try { localStorage.setItem('pulse.preferences', text); } catch (e) { /* private mode */ }
    });
  }
  if (app.ports && app.ports.printPage) {
    app.ports.printPage.subscribe(function () { window.print(); });
  }
})();
