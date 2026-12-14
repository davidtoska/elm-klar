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

## Library friction, slice S3 (detail screens and forms)

7. **Field labels of a `Form.Spec` are constants, so a Norwegian form needs an override on every control.**
   Where: every `Spec.text "Name"` etc. in `src/Page/*.elm`. The label is a plain `String` in the
   declaration (a constant, "never in a model"), but the application's language is a runtime setting.
   Workaround: pass `TextInput.label (t settings ...)` (last attribute wins) on each bound control, and
   `FormLayout.labels` for the summary. Not solvable that way: the texts of a `Spec.rows` group in the
   summary ("Line 2, Account: Required") and the group's own label use the declaration's English.
   A `Spec.labelFor : (Locale -> String) -> Spec c o -> Spec c o` would fix both.

2b. **`Table.dateTime` is not in this checkout.** The task note lists it; `src/Klar/Table.elm` has `date`,
   `maybeDate` and `money` only. Audit rows use `Timeline` with a `Time.Posix` (decoded with
   `Date.posixFromIso`), so nothing needed a timestamp column in S3. `Table.money` and
   `Money.minorDecoder` are used for the money columns now (finding 2 is resolved for single-currency
   columns; per-row currency needs `moneyIn`, a decoder that reads the currency field first).

8. **`Spec.text` without `required` produces `Maybe String`, `Spec.number` produces `Maybe Float` even when
   required on the control side.** The field handle is `Form.Field String` / `Form.Field (Maybe Float)`.
   The compiler messages explain it, but "optional text is a `Maybe`" is easy to get wrong in `Values`
   (an empty optional text is `Nothing`, and a server that wants `""` needs `Maybe.withDefault ""`).

9. **A 422 for a row field (`lines.2.debit`) needs hand mapping.** `Form.finish` with `Submission.Rejected`
   keeps unknown keys in the summary only. Workaround: split the keys, `Form.finish` the plain ones and
   `Form.rejected` (with `Form.problemInRow`) the row ones; `problemInRow` takes one accessor per call,
   so a `case` on the field name needs one call per branch (the accessors have different types).
   A `Submission.Rejected` that understood `group.N.field` keys (from `Spec.rows` and `serverKey`) would remove it.

10. **`Form.select` over a `Remote` option list needs a retry message the form does not own.**
    `Select.onRetry` takes an application message while the form's messages are `Form.Msg`; the account picker
    in `Page.EntryForm` has its own `ReloadAccounts`. Fine, but there is no hint in `Form.select` docs.

11. **No leave guard on the forms.** `LeaveGuard` needs wiring in `Main` (a dirty flag per page); S3 shows
    `FormLayout.unsavedFlag` only. Left for S4.
