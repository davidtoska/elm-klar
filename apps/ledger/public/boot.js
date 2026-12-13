// Mounting and two small browser facts only: the saved settings and a random seed for
// Idempotency-Keys. Business state, transport and interaction are Elm and Go.
const saved = (() => {
  try {
    return JSON.parse(localStorage.getItem('ledger-settings') || '{}');
  } catch (e) {
    return {};
  }
})();
const language = saved.language || (navigator.language || 'en').toLowerCase().startsWith('nb') || (navigator.language || '').toLowerCase().startsWith('no') ? 'nb' : 'en';
const app = Elm.Main.init({
  flags: { seed: crypto.randomUUID(), language: saved.language || language, mode: saved.mode || 'system' },
});
app.ports.saveSettings.subscribe((settings) => {
  try {
    localStorage.setItem('ledger-settings', JSON.stringify(settings));
  } catch (e) {
    // Private mode: the settings last until the page closes.
  }
});
