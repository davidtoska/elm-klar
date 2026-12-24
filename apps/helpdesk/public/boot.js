// Mounting only (COMMON 1.14). The page has no inline script because the Content-Security-Policy
// allows scripts from this origin only. The flags are { seed, language, preferences }: the seed
// makes Idempotency-Keys unique per page load, the language is the browser's, and preferences is
// the text Klar's Settings.encodePreferences wrote last time (or null). A port keeps it, another prints,
// and the third writes a survey link to the clipboard (Klar.CopyField).
(function () {
  var stored = null;
  try { stored = localStorage.getItem('helpdesk.preferences'); } catch (e) { stored = null; }
  var seed;
  try { seed = crypto.randomUUID(); } catch (e) { seed = Math.random().toString(36).slice(2) + Date.now().toString(36); }
  var app = Elm.Main.init({ flags: { seed: seed, language: navigator.language || 'en', preferences: stored } });
  app.ports.printPage.subscribe(function () { window.print(); });
  app.ports.copyToClipboard.subscribe(function (text) {
    if (navigator.clipboard) navigator.clipboard.writeText(text).catch(function () { /* refused: the text can be selected */ });
  });
  app.ports.savePreferences.subscribe(function (text) {
    try { localStorage.setItem('helpdesk.preferences', text); } catch (e) { /* private mode */ }
  });
})();
