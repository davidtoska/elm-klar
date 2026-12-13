// Mounting only. Business state, transport and interaction are Elm and Go.
// The one port keeps the language, colour mode and density between visits.
(function () {
  var stored = {};
  try { stored = JSON.parse(localStorage.getItem('fleet.preferences') || '{}'); } catch (e) { stored = {}; }
  var app = Elm.Main.init({ flags: stored });
  app.ports.savePreferences.subscribe(function (json) {
    try { localStorage.setItem('fleet.preferences', json); } catch (e) { /* private mode */ }
  });
})();
