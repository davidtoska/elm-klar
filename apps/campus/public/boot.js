// Mounting, flags and the two ports (COMMON 1.14). Nothing else.
(function () {
  var key = 'campus.preferences';
  var stored = null;
  try { stored = window.localStorage.getItem(key); } catch (e) { stored = null; }
  var app = Elm.Main.init({
    flags: { seed: crypto.randomUUID(), language: navigator.language, preferences: stored }
  });
  if (app.ports && app.ports.savePreferences) {
    app.ports.savePreferences.subscribe(function (text) {
      try { window.localStorage.setItem(key, text); } catch (e) { /* storage may be off */ }
    });
  }
  if (app.ports && app.ports.printPage) {
    app.ports.printPage.subscribe(function () { window.print(); });
  }
})();
