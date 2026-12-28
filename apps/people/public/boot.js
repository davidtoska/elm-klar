// Mounting and one small browser fact: the saved preferences (written by Elm with
// Settings.encodePreferences), so the sign-in page already has the person's language
// and mode. Business state, transport and interaction are Elm and Go.
const readPreferences = () => {
  try {
    return JSON.parse(localStorage.getItem('people.preferences') || '{}');
  } catch (e) {
    return {};
  }
};
const app = Elm.Main.init({
  flags: {
    seed: window.crypto && crypto.randomUUID ? crypto.randomUUID() : Date.now().toString(36) + Math.random().toString(36).slice(2),
    language: navigator.language || 'en',
    preferences: readPreferences(),
  },
});
if (app.ports.printPage) {
  app.ports.printPage.subscribe(() => window.print());
}
app.ports.savePreferences.subscribe((text) => {
  try {
    localStorage.setItem('people.preferences', text);
  } catch (e) {
    // Private mode: the choice lasts until the page closes.
  }
});
