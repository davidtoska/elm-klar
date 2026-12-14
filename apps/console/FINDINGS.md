# Console: findings

No Klar module was used in S1 (server only), so there is no library friction yet.

Plan notes (S1, 14 Dec):

1. Plan section 2 says the tenant permissions come in "eight groups" but lists nine; the
   catalogue has nine groups and 31 permissions.
2. The plan's 7 000 `role_permissions` rows do not fit "own grants and denials only":
   custom roles store only their differences, system roles store their grants.
3. `GET T/` is `/api/tenants/{tenant}` without a trailing slash, because Go's mux
   redirects the slashless form.
