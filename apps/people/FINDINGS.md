# People: findings about Klar

Friction met while building the first slices as a consumer. Format: what, where,
workaround. Klar was not changed.

1. **Wiring for a plain server `Table` is only visible in Harbor's `Main.elm`.**
   `ai/modules/Klar.Table.md` lists `Table.server` and `Table.remote`, but the
   request wiring (compare `Table.query` before and after `Table.update`, correlate
   replies) has to be copied from an app. Workaround: a generation counter for
   replies, `Remote.refresh` before the request, `Remote.settle` on the reply.
2. **Typed copy modules clash with `Msg` constructors.** Not Klar's fault, but
   `Copy.Key` constructors such as `SignOut` collide with `Msg` constructors under
   `exposing (Key(..))`. Workaround: a `...Label` suffix on the copy keys.
3. **`Table.filterSelect` for a server column** gives the selected value back only
   through `Table.query .filters` (`OneOf [ value ]`); the app maps column ids to
   its own query parameters by hand (`fetchEmployees` in `Main.elm`). Later slices
   should try `Klar.ServerList` with the filter bar, which owns this.
4. **No built-in persistence of language, theme and density.** `Settings` holds
   them, the application stores and restores them. Workaround: a `preferences` table
   and `PUT /api/me/preferences`, applied after sign-in.
5. **Built-in strings follow `Settings` only where the component gets
   `X.settings`.** A `Select` without `Select.settings` silently stays English.
   Workaround: every view passes `model.settings`. A klar-lint rule for a missing
   `settings` attribute would catch this.
6. **`PasswordInput` has its own `State` and `Msg` while `TextInput` is stateless**,
   so the sign-in form mixes two styles and the demo-user buttons call
   `PasswordInput.setValue`.

Open for later slices: `Klar.Tree` for the org chart, `PermissionMatrix` fed from
`GET /api/permissions`, `Form.Spec` with `serverKey` for the employee form (the
server already answers `fields` keyed by JSON names such as `emergencyPhone`).
