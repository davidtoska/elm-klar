// Mounting and two small browser facts only: the saved preferences (written by Elm with
// Settings.encodePreferences) and a random seed for Idempotency-Keys. Business state,
// transport and interaction are Elm and Go.
const read = () => {
  try {
    return JSON.parse(localStorage.getItem('ledger-preferences') || '{}');
  } catch (e) {
    return {};
  }
};
const browserLanguage = (navigator.language || 'en').toLowerCase();
const app = Elm.Main.init({
  flags: {
    seed: crypto.randomUUID(),
    language: browserLanguage.startsWith('nb') || browserLanguage.startsWith('no') ? 'nb' : 'en',
    preferences: read(),
  },
});
app.ports.saveSettings.subscribe((preferences) => {
  try {
    localStorage.setItem('ledger-preferences', JSON.stringify(preferences));
  } catch (e) {
    // Private mode: the preferences last until the page closes.
  }
});
