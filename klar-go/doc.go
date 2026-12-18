// Package klar is the server half of a Klar application: one SQLite file, one HTTP server,
// and everything every business application needs between the two.
//
// The application writes its tables, its users and its handlers. The package owns the rest:
// opening and migrating the database, sign-in and sessions, permissions per route, the
// request checks (origin, media type, body size), one transaction per change, replay of a
// repeated change (Idempotency-Key), the audit trail, lists, the error body, the
// security headers and the built client.
//
//	type User struct{ ID int64; Name, Role string }
//
//	func (u *User) Can(permission string) bool { return roles[permission][u.Role] }
//	func (u *User) AuditName() string          { return u.Name }
//
//	app, err := klar.Open(klar.Config[*User]{
//		Name:       "orders",
//		Database:   "data/orders.sqlite",
//		Migrations: migrations,
//		Files:      public.Files,
//		LoadUser:   loadUser,    // the active user with this id
//		Credentials: credentials, // the id and password hash of an email address
//		Session:    sessionBody, // what the client gets about the signed-in user
//	})
//
//	app.Route("GET /api/orders", "order.read", listOrders)
//	app.Route("POST /api/orders", "order.write", createOrder)
//
// A handler gets a [Ctx] and returns the answer as a value:
//
//	func createOrder(c *klar.Ctx[*User]) (any, error) {
//		var in orderIn
//		if err := c.Decode(&in); err != nil {
//			return nil, err
//		}
//		f := c.Fields()
//		if in.Customer == 0 {
//			f.Add("customer", "Choose a customer.", "Velg en kunde.")
//		}
//		if err := f.Err(); err != nil {
//			return nil, err
//		}
//		res, err := c.DB.Exec(`INSERT INTO orders(customer_id) VALUES(?)`, in.Customer)
//		...
//		c.Status = http.StatusCreated
//		return order, c.Audit("order.create", "order", id, "Order created", nil)
//	}
//
// # What a route does
//
// [App.Route] reads the method. A GET checks the session and the permission and runs the
// handler on the database. Every other method is a change: it also needs the same origin,
// application/json, a body of at most 1 MiB and an Idempotency-Key header; the handler runs
// in one transaction together with its audit rows and the stored answer, so a repeated
// request gets the first answer back and changes nothing. [App.Query] is for a POST that
// only reads.
//
// A Public route never reads the session. An [Anyone] route reads it when one comes (and
// is anonymous when none does, or it has ended), so one handler answers a stranger and a
// signed-in user: an article with or without "favorited". A change is never Public; a
// change anyone may call (a sign-up that ends in [Ctx.SignIn]) is Anyone. Without a
// session it runs in one transaction with its audit like any other, but needs no
// Idempotency-Key and is never replayed, since a key belongs to a user; every live session
// it ends (SignIn, SignOut) gets the audit row auth.logout. An upload always needs a session.
//
// [App.Upload] is the one way to take a file: a change like any other (session,
// permission, origin, Idempotency-Key, one transaction, audit, Problem), but its body is
// multipart/form-data of at most the route's own limit and 100 parts, held in memory
// whole, and the handler reads the [Part]s with [Ctx.Parts]. The key holds over the parts
// (names, file names, types and decoded bytes, in order), so a retry with a new boundary
// replays and other parts with the same key are a 422; a session by header
// ([Config].SessionHeader) may leave the key out, as on any change. The package stores no
// file; the handler does, where the application keeps its files. Every other change keeps
// its 1 MiB of JSON.
//
//	app.Upload("POST /api/stops/{id}/files", "pod.upload", 6<<20, uploadProof)
//
// A refused change leaves nothing behind. A fact that must outlive the refusal (a wrong
// code was entered) goes to [Ctx.OnRefusal], which runs after the rollback in a
// transaction of its own, once per attempt.
//
// The package serves these routes itself: GET /api/health, POST /api/session (sign in with
// {"email","password"}), GET /api/session and DELETE /api/session. An application whose
// API has its own sign-out route (another path or answer) ends the request's session there
// with [Ctx.SignOut], as DELETE /api/session does; [EndSessions] ends every session of a
// user. Only the package's own GET and DELETE /api/session go on for a user whom
// Config.Tenant refuses (a closed or deleted tenant); an application's sign-out route
// answers them like any other route.
//
// # Sessions
//
// The browser carries the session in an HttpOnly, SameSite=Strict cookie that no script
// can read, and by default that cookie is the only credential: an Authorization header is
// ignored. An application whose API serves clients that are not browsers (the RealWorld
// spec's) sets [Config].SessionHeader, and such a client carries the same session in a
// header instead: "Authorization: Token <token>" or
// "Authorization: Bearer <token>". The package reads it there for every route as it reads
// the cookie: the same twelve hours, the same permissions, Idempotency-Key and audit, and
// DELETE /api/session ends it (and the cookie's session, when both came). Such a client may
// leave out the Idempotency-Key (it knows nothing of it): the change is then not replayed.
// A header with either scheme decides alone (a wrong or empty token is a 401 beside a good
// cookie; on an Anyone route the request is anonymous); any other Authorization header is
// not the package's. A proxy in front of the server that adds its own
// "Authorization: Bearer" must strip it, or every browser session is a 401. The
// client gets the token only from an answer that holds [Ctx.SessionToken]: a sign-in
// route of the application's own returns it after [Ctx.SignIn]. A change that answers it
// stores a marker in its place, and a replay gets the replaying session's token.
//
//	app.Query("POST /api/users/login", klar.Public, func(c *klar.Ctx[*User]) (any, error) {
//		... // find the user
//		if err := c.SignIn(id); err != nil {
//			return nil, err
//		}
//		return map[string]any{"user": userBody(c.User, c.SessionToken())}, nil
//	})
//
// Never answer SessionToken from Config.Session or from any route the application's own
// page reads: the page would hand its scripts the secret of the HttpOnly cookie. An
// application whose only client is its own page never calls it.
//
// A session lasts twelve hours. An application whose rule is stricter (a tenant's own
// lifetime, an idle limit, an address allow-list, a second factor after the password) sets
// [Config].SessionPolicy: one function, asked on every request with a session and at every
// sign-in, that reads [Ctx.Session] (started, last seen, this request's client address,
// second factor confirmed) and answers nil (go on), sql.ErrNoRows (the session has ended:
// a 401) or a Problem (refused; the session stays). Only the package's own
// DELETE /api/session goes on whatever it answers; an application's own sign-out route is
// asked like any other. The package keeps the last use and its address in klar_sessions
// (see Tables), so idle and address rules need no session table of the application's; the
// change route that checks a code calls [Ctx.ConfirmSecondFactor]. Without SessionPolicy
// nothing of this runs.
//
// # Jobs
//
// A change the system makes by itself (a demo ticker's step, a scheduled job, an import
// running in the background) is [App.Run] with a [Job]: the handler gets a Ctx as on a
// route and runs as a change does, in one transaction with its audit rows (user_id NULL,
// user_name Job.Actor), rolled back on an error, with Ctx.OnRefusal and an optional
// Job.Key (it holds about a day). Never write klar_audit or open a transaction by hand for
// one: a step that keeps the same rules as a route calls the route's own helpers with c.DB.
// A run holds the write lock until it ends, so a step is short and a long import is many
// Runs.
//
//	err := app.Run(klar.Job{Actor: "System"}, func(c *klar.Ctx[*User]) (any, error) {
//		... // the step's writes, with c.DB
//		return nil, c.Audit("order.ship", "order", id, "Order shipped", nil)
//	})
//
// # Lists
//
// A [List] is the server side of a table: its columns, joins, conditions and sort keys.
// [Ctx.Page] answers one page of it for the client; [Ctx.All] runs the same list with the
// request's sort and no paging, at most 100 000 rows, for an export or a bulk action.
// A From that is a subquery takes its values as List.FromArgs; a sort key may name several
// columns ("e.last_name, e.first_name") and the direction applies to each. A list sets its
// own page size and the largest a request may ask for with List.PageSize and
// List.MaxPageSize (200 when left out, and the page size then 25 or that maximum when smaller). A filter with a fixed set of values reads
// them with [Ctx.Values] and its allowed values, so an unknown value is a 422; [In] then
// keeps those rows. [Ctx.Filter] gives the list's WHERE and its values for another query
// over the same rows: the counts per status beside the page, a board, a report.
//
//	var ids []int64
//	total, err := c.All(&l, 5000, func(rows *sql.Rows) error {
//		var id int64
//		err := rows.Scan(&id)
//		ids = append(ids, id)
//		return err
//	})
//
// # Tenants
//
// An application whose data is split into tenants (organisations, warehouses) sets
// [Config].Tenant. It runs on every signed-in request with the {tenant} of the route (the
// wildcard is named exactly so), or 0 when the pattern has none, and answers the tenant
// the request acts in and the user as they are inside it. From there the package does the
// rest: the route's permission and [Ctx.Require] ask that user, so they are the tenant's
// permissions; [Ctx.Tenant] gives the tenant to the handler; [Ctx.Audit] stores it in
// klar_audit.tenant_id; a [List] that names its Tenant column keeps only that tenant's
// rows (every row only when Config.Tenant answered 0); and an Idempotency-Key is the
// user's own and holds for one tenant. A tenant the user may not know of is a 404, never a
// 403. A Public route cannot name {tenant}.
//
//	Tenant: func(c *klar.Ctx[*User], tenant int64) (int64, *User, error) {
//		u := c.User
//		if tenant == 0 { // no {tenant} in the route: the session's own
//			if tenant = u.TenantID; tenant == 0 {
//				return 0, u, nil // staff outside every tenant: the platform permissions
//			}
//		} else if u.Kind == "member" && u.TenantID != tenant {
//			return 0, nil, sql.ErrNoRows // 404: another tenant does not exist for them
//		}
//		in, err := u.inTenant(c.DB, tenant) // the same person, with the tenant's permissions
//		return tenant, in, err
//	},
//
//	app.Route("GET /api/tenants/{tenant}/members", "member.read", listMembers)
//
//	func listMembers(c *klar.Ctx[*User]) (any, error) {
//		l := klar.List{Columns: "u.id, u.name", From: "users u", Tenant: "u.tenant_id", ...}
//		return c.Page(&l, scanMember)
//	}
//
// A record read by id inside a tenant is looked up with "AND tenant_id = ?" and
// c.Tenant(), and is c.NotFound() when it belongs to another: the package cannot do that.
//
// # The client
//
// Everything outside /api/ is the built client (Config.Files). A page (.html, and
// index.html for a deep link) is sent with Cache-Control: no-store, so Back after
// sign-out shows no data; every other file with no-cache; the API with no-store.
//
// # Errors
//
// Every failure is a [Problem]: {"code","message","fields","current"} with the HTTP status.
// A handler returns one with [Ctx.Fail], [Ctx.NotFound], [Ctx.Require], [Ctx.Invalid] or
// [Fields.Err]. Any other error is logged and answered as 500 without its text.
//
// An API whose public spec has an error body of its own sets [Config].ErrorBody, which
// turns each Problem into that body; the status stays the Problem's (return a non-nil value):
//
//	ErrorBody: func(p *klar.Problem) any { // RealWorld: {"errors":{"title":["can't be blank"]}}
//		errs := map[string][]string{"body": {p.Message}}
//		if len(p.Fields) > 0 {
//			errs = map[string][]string{}
//			for field, message := range p.Fields {
//				errs[field] = []string{message}
//			}
//		}
//		return map[string]any{"errors": errs}
//	},
//
// A 422 "validation" names every field that needs attention in one answer: the fields of
// each such Problem in the error (several joined with errors.Join, the first's text kept
// for a field named twice) and every query parameter the readers ([Ctx.Values], [Ctx.Ints],
// [Ctx.Date], [Ctx.Bool], and page, pageSize, sort and dir in [Ctx.Page]) could not read.
// So a handler reads all its parameters, then returns their errors joined:
//
//	from, err1 := c.Date("from")
//	to, err2 := c.Date("to")
//	if err := errors.Join(err1, err2); err != nil {
//		return nil, err // names from and to when both are wrong
//	}
//
// # Tables
//
// The package keeps schema_migrations, klar_sessions, klar_idempotency and klar_audit in the
// application's database. Of klar_sessions the application may read (to list a user's
// sessions) user_id, created_at, expires_at, last_seen_at and address, and ends them with [EndSessions]:
// the moments are UTC RFC 3339; last_seen_at is the last use noted while
// [Config].SessionPolicy is set, to the minute (NULL for a session older than the column:
// read COALESCE(last_seen_at, created_at)), and address the client address of that use
// (” when none was noted). Of the rest only klar_audit is for the application to read:
// id, at (UTC RFC 3339), user_id, user_name, action, entity, entity_id, summary, detail (JSON),
// idempotency_key and tenant_id (NULL outside a tenant; a seed of tenant data sets it).
// entity_id is the record id given to [Ctx.Audit]: a whole number, or a text for an
// application whose records have text ids, which scans it into a string. A
// text that is the plain decimal form of an int64 ("12") is stored as that number, ""
// as 0, and a text that reads as a number in any other form ("007", "1e3", " 12") is
// refused, so what is stored is what was given.
// Write to it only with [Ctx.Audit], in a request or an [App.Run]. A seed, which runs
// before the server, may insert the rows itself, with the same shape:
//
//	INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary)
//	VALUES('2026-12-15T09:00:00Z', NULL, 'system', 'order.import', 'order', 42, 'Order imported')
//
// at is UTC RFC 3339 (time.RFC3339 of a UTC time), user_id is NULL for the system, and
// detail ('{}' when left out) is a JSON object.
//
// A database migrated before the package, with a table migrations of versions 1 to n, is
// taken over on the first Open; the old table stays as migrations_before_klar (see
// [Migration]).
//
// # SaaS services (opt-in)
//
// Every business application eventually needs the same supporting services. Each service
// below is opt-in, creates its own klar_* tables idempotently, respects [Ctx.Tenant],
// audits writes and uses no external systems:
//
//   - Optimistic concurrency: [Ctx.Conflict], [Ctx.CheckVersion] and [UpdateVersioned]
//     return standardized 409 Problems with Current for Klar.ConflictResolver.
//   - Preferences and saved views: [App.EnablePreferences] (GET/PUT /api/preferences) and
//     [App.EnableSavedViews] (CRUD /api/saved-views with sharing and 409 versioning).
//   - Notifications and live changes feed: [App.EnableNotifications] + [Ctx.Notify], and
//     [App.EnableChangesGuarded] (or [App.EnableChanges]) + [Ctx.EmitChange] (GET /api/changes?since=...).
//   - Virtual clock, atomic counters, durable jobs and outbox: [NewClock], [NextCounter] /
//     [Ctx.NextNumber], [App.EnableJobs] (SQLite job queue with leases, backoff, dead-lettering
//     and admin routes) and [App.EnableOutbox] (transactional email & webhook outbox; autonomous
//     by default until a sender hook is configured).
//   - Full-text search and safe CSV: [NewFTSIndex] (SQLite FTS5 with safe query sanitization),
//     [CSVExport] / [ExportListCSV] (spreadsheet formula-injection neutralized) and two-phase
//     [ParseCSVImport] with per-row validation preview.
//   - Collaboration: [App.EnableHistory] (field-by-field diffs from klar_audit),
//     [App.EnableComments] (threaded comments), [App.EnableAttachments] (SHA-256 content-addressed
//     disk store) and [App.EnableTags].
//   - State machines and deterministic demo data: [NewStateMachine] / [Apply] (legal transitions,
//     permission per transition, audited) and [NewDemo] (seeded Norwegian & English seed data).
//
// # Composable entities and resources
//
// [NewResource] reflects klar:"..." struct tags once at startup (required, min, max, email,
// sort, search, filter, readonly, detail, hidden, col=..., enum=...) and composes traits
// ([TraitIdentity], [TraitVersioned], [TraitTimestamps], [TraitTenant], [TraitArchivable],
// [TraitOwned], [TraitOrdered], [TraitStatus]). [Money] fields map to two SQLite columns
// (<col>_amount, <col>_currency). By default [MountResource] ignores client-supplied
// ownerId and status on POST/PUT ([ResourceOptions.AllowInputOwner] / [ResourceOptions.AllowInputStatus]
// default to false) to prevent mass assignment, and supports [ResourceOptions.ScopeList] and
// [ResourceOptions.ScopeRecord] for Level-3 record isolation. [MountResource] verifies the SQLite schema
// at startup (failing fast on missing columns) and registers CRUD + archive/restore routes
// using Row, Detail and Input DTO projections with the [Entity] ({meta, fields}) envelope.
// [ResourceSpec.Contract] exposes the schema descriptor for Go-to-Elm contract verification
// against Klar.Entity without code generation. [Config.ExternalDB] and [Config.Authenticate]
// let an external host such as github.com/davidtoska/elm-klar/klar-go/platform reuse its pooled
// per-tenant SQLite handle and unified authentication directly.
//
// For multi-tenant SaaS hosting (unified identity, tenant lifecycle, database per tenant,
// plans, feature flags, platform staff admin with TOTP & dual approval, and tenant self-service
// admin with 3-level access control), see subpackage github.com/davidtoska/elm-klar/klar-go/platform.
package klar
