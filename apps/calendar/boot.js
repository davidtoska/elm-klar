// Starts Northstar: reads the kept preferences, passes the flags and wires the two ports.
(function () {
  var key = "northstar.preferences";
  var kept = null;
  try {
    kept = window.localStorage.getItem(key);
  } catch (e) {
    kept = null;
  }
  // A screen reader reads the page, and its title, in the language of the root element. The cookie tells the server,
  // which answers somebody who has not chosen a language in that of the page.
  function speak(text) {
    var locale = /^(nb|nn|no)\b/i.test(navigator.language || "") ? "nb" : "en";
    try {
      locale = JSON.parse(text).locale || locale;
    } catch (e) {}
    document.documentElement.lang = locale;
    document.cookie = "northstar_language=" + (locale === "nb" ? "nb" : "en") + "; path=" + location.pathname.replace(/[^/]*$/, "") + "; max-age=31536000; samesite=lax";
  }
  speak(kept);
  var app = Elm.Main.init({
    flags: {
      seed: window.crypto && crypto.randomUUID ? crypto.randomUUID() : String(Date.now()) + Math.random().toString(36).slice(2),
      language: navigator.language || "en",
      preferences: kept
    }
  });
  if (app.ports && app.ports.savePreferences) {
    app.ports.savePreferences.subscribe(function (text) {
      speak(text);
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
