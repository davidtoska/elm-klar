# Google Calendar: connection, synchronization and validation

Northstar now has a server-side Calendar API integration. It connects Google to
an existing local account; it does not implement Google SSO. The old browser-token
import interface has been replaced in the UI by **Connections and import**.
Google remains authoritative. Mirrors are private, read only, and cannot be shared,
locally edited, or used to send local RSVPs. No Google events are created or changed.

## Try the simulator

Run the normal demo, sign in as Ada, and open **Connections and import**:

1. **Connect demo Google account**, then **Choose Google calendars**.
2. **Synchronize Demo Google calendar**, then **Sync now**.
3. Return to Calendar to load the new Google mirror. Two events appear today.
4. Under Connections, **Change remote event** and **Sync now**: its revision changes.
5. **Delete remote event** and sync: it disappears locally.
6. **Expire sync token** and sync: a full replacement repairs the mirror.
7. Simulate **Rate limit (429)**, **Outage**, or **Revoke access (401)**, then sync.
   Old events remain and the error/retry time appear. **Clear error**, then wait
   for the retry time; repeated Sync now clicks cannot bypass error backoff.
8. **Disconnect and remove mirrors** removes the local grant and synchronized data.

The simulator is explicitly labeled and available only with `--demo`. It uses the
same pagination, cursor, deletion, transaction, lease and retry pipeline as the real
adapter. Its fake transport is not evidence of successful access to Google itself.

## Test a real Google account

Real connections are disabled in demo mode: anyone can impersonate the six demo
identities. A server also refuses to start with `--demo` against a database containing
real Google grants. Use the private launcher and its separate `google-private.sqlite`.

In a Google Cloud project you control:

1. Enable **Google Calendar API**.
2. Configure the OAuth consent screen. If the app is in testing, add your own Google
   account as a test user. Request only `https://www.googleapis.com/auth/calendar.readonly`.
3. Create an OAuth client of type **Web application**. Add this authorized redirect
   URI exactly: `http://localhost:8080/api/connections/google/callback`.
4. Download that client's JSON to a private location outside this repository.
5. From the repository root, run:

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/calendar-google-private.ps1 -CredentialsFile 'C:\private\google-client.json'
   ```

6. Open `http://localhost:8080/`, register a local account with a private password,
   then open **Connections and import** and **Connect real Google account**.
7. On Google's own page, choose your Google account and grant read-only access.
   No Google password or tokens should be pasted into chat.
8. Choose one calendar, synchronize it, and check its events in Northstar Calendar.

The launcher builds Elm, runs the Go server on loopback without demo login, creates
one random encryption key in ignored `apps/calendar/data/google-token.key`, and
restores its environment when stopped. Keep that key with a protected backup; losing
it makes saved grants unreadable. The downloaded OAuth JSON and the key must remain
private. A deployment needs a managed secret store, HTTPS and hardened authentication;
this loopback experiment is not a production identity system.

Manual server settings are `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`,
`GOOGLE_REDIRECT_URI`, and `GOOGLE_TOKEN_KEY` (base64 encoding of 32 random bytes).
Keep the redirect stable; an ephemeral port will not match the registered OAuth URI.
A mounted app uses its prefix in the redirect, e.g. `/calendar-app/api/connections/google/callback`.

### Real-account acceptance checklist (pending user consent)

- [ ] Grant access and discover the expected calendar; verify the selected account.
- [ ] Initial sync: timed/all-day events, time zones, recurrence and changed instances.
- [ ] Edit an event in Google and observe the change after a scheduled poll.
- [ ] Delete an event in Google and observe deletion locally.
- [ ] Close Northstar's browser, edit Google, reopen after 3 minutes and check the mirror.
- [ ] Restart Go with the same database and key: cursor/grant remain usable.
- [ ] Revoke consent in Google account settings: failure appears, old data remains.
- [ ] Reconnect access and observe recovery; disconnect removes local mirrored data.

This checklist has not been marked complete. No real Google account has been used
by the automated tests or connected by the agent.

## Polling and integrity contract

| Concern | Implemented behavior |
| --- | --- |
| Browser notifications/status | Every 15 seconds, only while visible; refresh on return. Session generations and request tickets reject stale responses. |
| Background synchronization | Go checks due work every 5 seconds, up to 8 streams per batch. A successful stream schedules its next poll 120–180 seconds later. No browser is required. |
| Initial collection | Paginated `events.list`, `maxResults=2500`, `showDeleted=true`; retain recurring masters instead of expanding indefinitely. |
| Incremental collection | Persist `nextSyncToken` only with the complete final page; reuse the original token across every page of the next batch. |
| Atomicity | Collect and validate the batch before a short SQLite transaction applies events/deletions and advances the token. Network requests hold no SQL write lock. |
| Token invalidation | HTTP 410 restarts full collection once. Previous data stays visible until the complete replacement commits. |
| Remote deletion | Delete cancelled standalone events/masters; retain cancelled recurring-instance tombstones for recurrence expansion. |
| Authorization | Offline authorization-code flow, random one-use 10-minute state bound to the local session, server token exchange/refresh, AES-GCM encryption bound to the local account. |
| Expired/rejected bearer | Refresh proactively before expiry; an unexpected 401 triggers one refresh/retry. Persistent errors require reconnecting. |
| Rate limits/outage | Exponential delay 30s through 1920s plus random jitter; honor a larger Retry-After, capped at 24 hours. Old events and cursor remain. |
| Duplicate work/crash | SQLite conditional 90-second leases prevent overlapping polls. A crashed process's lease expires, and committed cursors survive restart. |
| Disconnect during a poll | Recheck stream identity, cursor and lease before applying; an old job cannot recreate disconnected data. |
| Bounds | Up to 25 selected calendars per local account, 50,000 event records per sync batch, 1,000 pages, 10,000 discovered calendars. Exceeding a bound retains previous events and reports failure. |
| Privacy | External attendees never become invitations to local users. Mirrors cannot be mutated through the ordinary calendar API, including RSVP shortcuts. |

Synchronization is one-way by design. Two-way editing would need an outbox,
etags/If-Match, conflict policy and explicit attendee-email/sendUpdates policy before
it could be called safe or reliable. Google's push notifications are not installed:
they need a reachable HTTPS callback, channel validation, expiry/renewal and a queue;
they are change hints that would still trigger this incremental fetch path.

The current queue is sequential and bounded, using one SQLite connection. It is a
working local polling implementation, not a capacity claim for thousands of Google
accounts. Large rollouts need quota/load measurements, worker scaling, per-account
refresh serialization, queue observability and retention. The legacy calendar HTTP
API still loads the local calendar aggregate; the SQL task/directory scalability
does not imply equivalent calendar read scalability. Source calendars removed from
Google report failure and retain their mirror until disconnected; calendar renames
and Google ACL changes are not continuously mirrored. The client reloads mirrored
events when navigating back to Calendar; background status updates do not silently
replace an event being edited.

The existing date-based Elm renderer is not complete Google recurrence parity:
it drops `WKST` and the time of `UNTIL`, treats exclusions by date, and uses wall-time
expansion in the display zone. Complex rules and recurring events spanning different
source/display daylight-saving transitions need additional work and real-account
validation. Unknown rules may show only their first occurrence. Raw Google data stays
intact in SQL so a stronger projection can be added without losing provider state.
The new adapter tests cancelled daily instances and moved timed instances after DST;
those checks do not establish every recurrence/time-zone combination.

## Automated evidence

`server/connections_test.go` exercises sharing/notification consent and isolation,
idempotent retries, rejection/cancellation, revoked calendar ownership, paginated
initial/incremental sync, deletion, 410 recovery, rate-limit/outage/revocation backoff,
read-only/private mirrors, disconnect cleanup, encryption and account binding,
session-bound one-use OAuth state, offline-token refresh, cursor persistence, and
rollback when the second HTTP page fails, background timer polling without a browser, recurring exception projection without source mutation, and disconnect while an HTTP response is still in flight. A local HTTP Google substitute checks
actual bearer requests and token exchange; it is not a Google production endpoint.

`scripts/connections-browser.test.mjs` uses real Chromium against the mounted Go
application: share through the actual Elm UI, switch to Bob, accept, switch to Ada,
read the confirmation, connect the simulator, synchronize, change/delete events,
exercise 429 and disconnect. Existing calendar/workplace suites remain regression
checks for the surrounding product.

Primary references used while building:
[Google incremental synchronization](https://developers.google.com/workspace/calendar/api/guides/sync),
[web-server OAuth](https://developers.google.com/identity/protocols/oauth2/web-server),
[Calendar error handling](https://developers.google.com/workspace/calendar/api/guides/errors).
