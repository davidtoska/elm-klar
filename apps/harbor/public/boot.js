// Mounting only (COMMON 1.14). The flags are { seed, language, preferences }: the seed makes
// command ids unique per page load, the language is the browser's, and preferences is the text
// Klar's Settings.encodePreferences wrote last time (or null). The one port keeps it.
(function () {
  var stored = null;
  try { stored = localStorage.getItem('harbor.preferences'); } catch (e) { stored = null; }
  // The language of the document, for screen readers and hyphenation: the saved one, else the browser's.
  function setLang(text) {
    var code = null;
    try { code = JSON.parse(text).locale; } catch (e) { code = null; }
    if (code !== 'nb' && code !== 'en') code = /^(nb|no|nn)/i.test(navigator.language || '') ? 'nb' : 'en';
    document.documentElement.lang = code;
  }
  setLang(stored);
  var seed;
  try { seed = crypto.randomUUID(); } catch (e) { seed = Math.random().toString(36).slice(2) + Date.now().toString(36); }
  var app = Elm.Main.init({ flags: { seed: seed, language: navigator.language || 'en', preferences: stored } });
  app.ports.savePreferences.subscribe(function (text) {
    setLang(text);
    try { localStorage.setItem('harbor.preferences', text); } catch (e) { /* private mode */ }
  });
  if (app.ports.printPage) { app.ports.printPage.subscribe(function () { window.print(); }); }
})();
