# Console: findings

S1 used no Klar module. S2 (Klar shell, ServerList, FilterBar, Table, PasswordInput, StatusPage, Toast) found no library gap; the notes below are about the plan and the machine.

Plan notes (S1, 14 Dec):

1. Plan section 2 says the tenant permissions come in "eight groups" but lists nine; the
   catalogue has nine groups and 31 permissions.
2. The plan's 7 000 `role_permissions` rows do not fit "own grants and denials only":
   custom roles store only their differences, system roles store their grants.
3. `GET T/` is `/api/tenants/{tenant}` without a trailing slash, because Go's mux
   redirects the slashless form.

S2 notes (15 Dec):

4. The plan's S2 asks for a Tenants filter on "tag", "created" and "MRR". `Rule.valuesOf` reads only
   choice fields, so `Api.Tenants.listParams` reads the text, date and number conditions straight under the
   root "all of" of `Rule.settled` by hand (a nested group is not sent). Not a library defect, but every
   server list with non-choice filters will write this walk; a `Rule.conditionsOf` returning
   `List { field, operator, values }` for the top group would remove it (request only).
5. The demo-users answer carries no password (TestDemoUsersOnlyWithDemo), so the sign-in page builds
   `console-<role>-1` itself.
6. The browser file could not be run to green in this session: the machine was saturated (about a dozen
   `python` processes at 30-75 000 s of CPU, started by other lanes) and every CDP call timed out at 15 s,
   a `go build` took over 3 minutes. See the lane report.
