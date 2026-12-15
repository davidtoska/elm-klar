// Starts Northstar: reads the kept preferences, passes the flags and wires the two ports.
(function () {
  var key = "northstar.preferences";
  var kept = null;
  try {
    kept = window.localStorage.getItem(key);
  } catch (e) {
    kept = null;
  }
  var app = Elm.Main.init({
    flags: {
      seed: window.crypto && crypto.randomUUID ? crypto.randomUUID() : String(Date.now()) + Math.random().toString(36).slice(2),
      language: navigator.language || "en",
      preferences: kept
    }
  });
  if (app.ports && app.ports.savePreferences) {
    app.ports.savePreferences.subscribe(function (text) {
      try {
        window.localStorage.setItem(key, text);
      } catch (e) {}
    });
  }
  if (app.ports && app.ports.printPage) {
    app.ports.printPage.subscribe(function () {
      window.print();
    });
  }
})();
