// Mounting, flags and the two ports (COMMON 1.14). Nothing else.
(function () {
  var key = 'campus.preferences';
  var stored = null;
  try { stored = window.localStorage.getItem(key); } catch (e) { stored = null; }
  var app = Elm.Main.init({
    flags: { seed: crypto.randomUUID(), language: navigator.language, preferences: stored }
  });
  // The page's own language follows the chosen one, for a screen reader that reads the html element.
  function setLang(text) {
    try {
      var code = JSON.parse(text).locale;
      if (code === 'nb' || code === 'en') document.documentElement.lang = code;
    } catch (e) { /* not a preferences text */ }
  }
  if (stored) setLang(stored);
  if (app.ports && app.ports.savePreferences) {
    app.ports.savePreferences.subscribe(function (text) {
      setLang(text);
      try { window.localStorage.setItem(key, text); } catch (e) { /* storage may be off */ }
    });
  }
  if (app.ports && app.ports.printPage) {
    app.ports.printPage.subscribe(function () { window.print(); });
  }
})();
