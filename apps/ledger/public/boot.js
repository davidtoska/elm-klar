// Mounting and two small browser facts only: the saved preferences (the text Elm wrote with
// Settings.encodePreferences, or null) and a random seed for Idempotency-Keys. Business state,
// transport and interaction are Elm and Go.
const KEY = 'ledger.preferences';
const read = () => {
  try {
    return localStorage.getItem(KEY);
  } catch (e) {
    return null;
  }
};
const app = Elm.Main.init({
  flags: {
    // over plain http on another name than localhost there is no randomUUID
    seed: window.crypto && crypto.randomUUID ? crypto.randomUUID() : Date.now().toString(36) + Math.random().toString(36).slice(2),
    language: navigator.language || 'en',
    preferences: read(),
  },
});
app.ports.printPage.subscribe(() => window.print());
app.ports.savePreferences.subscribe((text) => {
  try {
    localStorage.setItem(KEY, text);
  } catch (e) {
    // Private mode: the preferences last until the page closes.
  }
});
