// Mounting only (COMMON 1.14). The flags are { seed, language, preferences }: the seed makes
// Idempotency-Keys unique per page load, the language is the browser's, and preferences is the
// object the server last sent (or null). The one port keeps it for the sign-in page.
(function () {
  var stored = null;
  try { stored = JSON.parse(localStorage.getItem('console.preferences')); } catch (e) { stored = null; }
  var seed;
  try { seed = crypto.randomUUID(); } catch (e) { seed = Math.random().toString(36).slice(2) + Date.now().toString(36); }
  var app = Elm.Main.init({ flags: { seed: seed, language: navigator.language || 'en', preferences: stored } });
  app.ports.savePreferences.subscribe(function (value) {
    try { localStorage.setItem('console.preferences', JSON.stringify(value)); } catch (e) { /* private mode */ }
  });
  if (app.ports.copyToClipboard) {
    app.ports.copyToClipboard.subscribe(function (text) {
      try { navigator.clipboard.writeText(text); } catch (e) { /* not a secure page */ }
    });
  }
  if (app.ports.printPage) {
    app.ports.printPage.subscribe(function () {
      try { window.print(); } catch (e) { /* no printer */ }
    });
  }
})();
