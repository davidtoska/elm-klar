(function () {
  var stored = null;
  try { stored = localStorage.getItem('klar.saas.preferences'); } catch (e) { stored = null; }
  var seed;
  try { seed = crypto.randomUUID(); } catch (e) { seed = Math.random().toString(36).slice(2) + Date.now().toString(36); }
  var app = Elm.Main.init({ flags: { seed: seed, language: navigator.language || 'en', preferences: stored } });
  app.ports.savePreferences.subscribe(function (text) {
    try { localStorage.setItem('klar.saas.preferences', text); } catch (e) { /* private mode */ }
  });
  if (app.ports.copyToClipboard) {
    app.ports.copyToClipboard.subscribe(function (text) {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).catch(function () {});
      }
    });
  }
})();
