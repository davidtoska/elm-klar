# Ledger: findings about Klar

Friction met while building the first slices as a consumer of the public API.
Format: what, where, workaround. Nothing in the library was changed.

1. **A `ServerList.State` cannot be created without its first request.**
   Where: `Main.init` and `signedOut`. The model needs a state before the page that owns
   the list is opened, but `ServerList.init` returns a `Step` whose requests must be sent.
   Workaround: keep `(ServerList.init "accounts" []).state` as a placeholder and call
   `ServerList.init` again, once, when the route is entered (`enter`, guarded by a
   `...Started` flag). A `ServerList.empty` (a state that has asked nothing) would remove
   the flag.

2. **Money columns need a `Money.Money` per row, and `Money.fromMinor` returns a `Maybe`.**
   Where: `accountColumns`, `journalColumns`. Amounts arrive as integer minor units with
   a currency code, so a `Table.money` column needs `Maybe.withDefault` on every row.
   Workaround: `Table.text` with a formatted string (`Money.toAmountString`) plus
   `Table.alignRight`. A `Table.minor : ColumnId -> String -> (row -> (String, Int)) ...`
   would fit servers that send minor units.

3. **Settings are not persisted by Klar, so a language or mode choice needs a port.**
   Where: `Main.saveSettings` and `public/boot.js`. This is by design (Klar has no ports), but
   every application writes the same ten lines; an opt-in `Settings.encode` / `Settings.decoder`
   pair would at least fix the keys.

4. **A guessed icon name fails late.** `Icon.landmark` does not exist; the compiler hint
   lists near names. Fine, but the icon index in `ai/` has no search by meaning, so the first
   compile was the lookup (found `Icon.layers`).

5. **`ServerList.Request` has `page` and `limit`, the server wants `page` and `pageSize`.**
   Trivial mapping in `Api.listUrl`; noted because every application writes it.
   Sorting by more than one column (`Table.multiSort`) has no server convention to follow;
   the Ledger API takes one `sort` and one `dir`.

6. **Sign-in form: `Button.submit` inside a `<form>` and `PasswordInput.onEnter` both fire on Enter.**
   Workaround: `SubmitSignIn` ignores a second submit while `submitting` is true.
   Without `onEnter` the password field's Enter would still submit through the form, so
   `onEnter` may be redundant; the docs do not say.
