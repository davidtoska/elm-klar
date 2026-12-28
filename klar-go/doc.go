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
// application/json (when it has a body: an action without arguments sends none), at most
// 1 MiB of it and an Idempotency-Key header; the handler runs in one transaction together
// with its audit rows and the stored answer, so a repeated request gets the first answer
// back and changes nothing. [App.Query] is for a POST that only reads.
//
// A route on one record reads its {id} with [Ctx.PathID], which answers 404 when it is no
// number. When there is no such record the query gives sql.ErrNoRows, and a handler that
// returns that error as it is answers 500: say [Ctx.NotFound].
//
//	id, err := c.PathID("id") // of "POST /api/orders/{id}/close"
//	if err != nil {
//		return nil, err
//	}
//	err = c.DB.QueryRow(`SELECT status FROM orders WHERE id=?`, id).Scan(&status)
//	if errors.Is(err, sql.ErrNoRows) {
//		return nil, c.NotFound()
//	}
//
// The 1 MiB of JSON is fixed: a file goes through [App.Upload], never as text in JSON.
//
// A route has one permission. When the permission depends on the change itself (closing an
// order needs more than renaming it), the route is SignedIn and the handler asks
// [Ctx.Require] once it has read the body:
//
//	if in.Status == "closed" {
//		if err := c.Require("order.close"); err != nil {
//			return nil, err
//		}
//	}
//
// # The Idempotency-Key
//
// A key names one write the user meant to make, for a day. The client makes a new one when
// the user presses Save and sends the same one again only when it repeats that very request
// after a lost answer. Build it of what is written and something no other visit can make:
// the document's id, its revision and a random part (or one per visit, from the server or
// the page's start time in milliseconds): "order-42-r7-9f3c21". Never use a counter alone
// ("save-3"): it starts again when the page is opened, and the next save then meets
// yesterday's key. With another body that is a 422 "idempotencyKeyReused"; with the same
// body it is worse, the old answer again and nothing written.
//
// So the same request may carry the old key only when it is the same wish. What adds
// something (an order, a payment, a comment) or carries a revision keeps its key while its
// answer is missing, and is then done once. What sets a state, and is harmless to do twice
// (close, deactivate, publish, "confirm all"), takes a new key at every press: with the old
// one, a second "close" after somebody has opened the record again gets the first answer and
// closes nothing. Such a handler meets a repeat of a press that went through: it answers as
// usual when things are so already, not with a 409, tells nobody twice, and calls
// [Ctx.NoAudit], so that the log has one change and not two. What sets a state and tells
// somebody each time keeps its key, and carries a value that every such change raises, read
// when the wish began: a client that reads it again for the retry sends another request. A
// value the client sends only to tell two presses apart must be a field of the struct the
// handler decodes into, though the handler never reads it: [Ctx.Decode] refuses a field it
// does not know with a 400. Klar.Api has write and writeAnew for the two kinds.
//
// The stored answer is the whole answer. A change that answers with a secret shown once
// calls [Ctx.NoReplay], and a repeat is then a 409 "alreadyDone". A write nobody would look
// for in the log (an automatic draft save, a preview that is rolled back) calls
// [Ctx.NoAudit].
//
// A replay writes nothing, with one exception: the replay of a sign-out (DELETE
// /api/session, or a route that calls [Ctx.SignOut]) ends the session it came with. A
// client that lost the first answer may send the same key after the next sign-in, and an
// answer that says "signed out" must be true. It does so in another tenant too, and with
// NoReplay, though the answer is then the 409.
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
// transaction of its own, once per attempt. A write to c.DB before the refusal is always
// rolled back with it, so a counter of wrong codes belongs in OnRefusal too.
//
// The package serves these routes itself: GET /api/health, POST /api/session (sign in with
// {"email","password"}), GET /api/session and DELETE /api/session. An application whose
// API has its own sign-out route (another path or answer) ends the request's session there
// with [Ctx.SignOut], as DELETE /api/session does; [EndSessions] ends every session of a
// user. Three more groups of routes are there when the application asks for them:
// [App.ServePreferences], [App.ServeViews] and [App.ServeNotifications].
// Only the package's own GET and DELETE /api/session go on for a user whom
// Config.Tenant refuses (a closed or deleted tenant); an application's sign-out route
// answers them like any other route.
//
// [Config].Wrap puts a handler of the application's own in front of all this, for a plain
// handler under another prefix (/v1 with API keys) or a request log; both ServeHTTP and
// Serve run it. What it answers itself has none of the package's checks. Such a handler
// reaches the database with app.DB() when a request comes, through a variable declared
// before [Open]; the comment on Wrap shows it.
//
// # Language
//
// The package's messages and [Ctx.Say] come in English or Norwegian Bokmål, by the
// Accept-Language header. A browser always sends that header, so an application whose users
// choose a language calls [App.ServePreferences]: the locale a user has stored then wins on
// every request with a session, in errors, in files and in the answer that stored it, and the
// header decides for a user who has stored none. Every answer names its language in
// Content-Language.
//
// A text the application keeps in both languages (a catalogue with name_en and name_nb) is
// picked with c.Say(nameEn, nameNb) where the handler builds its answer.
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
// [Ctx.SignIn] writes the audit row auth.login, as POST /api/session does, so a sign-in
// route of the application's own is in the log without more.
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
// # Preferences
//
// [App.ServePreferences] keeps each user's language, light or dark mode and density, and the
// keys the application declares, each with the values it may have:
//
//	app.ServePreferences(map[string][]string{"zone": {"browser", "utc"}}) // nil for no more keys
//
// PUT /api/preferences takes any part of them, each a text ({"mode":"dark"}), lays it over what
// is stored and answers all of them. A key that is not declared is a 400, so a misspelt one is
// never stored; a value that is not allowed is a 422 that names the ones that are. The client
// reads them from the session, where Config.Session puts what [Ctx.Preferences] answers:
//
//	Session: func(c *klar.Ctx[*User]) (any, error) {
//		preferences, err := c.Preferences()
//		return map[string]any{"name": c.User.Name, "preferences": preferences}, err
//	},
//
// A user who never chose gets null there, not a default of the server's, and the client keeps
// the browser's language and look. A page that shows text the server wrote loads it again in
// the answer to the PUT, not beside it: before that answer the old language still holds.
//
// # Saved views
//
// [App.ServeViews] keeps each user's saved views of the lists it names:
//
//	app.ServeViews("orders", "customers")
//
// GET and PUT /api/saved-views/{list} carry {"views": [...], "default": "text" or null}. A PUT
// replaces the whole list, so the client sends one only after it has read the views. In an
// answer views is null for a user who never saved that list, and [] for one who saved it empty;
// in a PUT it is always an array, of at most 100 views and 64 KiB, each an object with a name.
// The package looks at nothing else in a view and stores it as it came. default names a view
// that is not in views, a fixed one that the client shows to everybody; the package cannot
// check that there is one. A PUT of what is stored already changes nothing and writes no audit row.
//
// Views that several people share, with a permission to change them, are records of the
// application's own, with a table and routes of their own.
//
// # Notifications
//
// [Notify] sends a notice to users, and [App.ServeNotifications] serves each user's inbox. The
// notice is a code and its values, which the client words in the reader's language:
//
//	if err := klar.Notify(c.DB, c.Now(), klar.Notification{
//		Kind: "bill.rejected", Entity: "bill", EntityID: b.ID,
//		Params: map[string]any{"number": b.Number, "by": c.User.Name, "reason": comment},
//	}, b.EnteredBy); err != nil {
//		return nil, err
//	}
//
// With c.DB the notice is part of the change or the Run: a refused change sends none. It has no
// tenant; where the reader must see which one it is about, that goes in Params.
//
// GET /api/notifications answers {"items","unread"}. The items are the newest 100 that are not
// dismissed together with the newest 100 of those that are unread, highest id first, so that
// marking what is shown as read empties an inbox of any size; unread counts them all. POST
// /api/notifications/read and /api/notifications/dismiss take {"ids":[1,2]}, at most 500, and
// answer the inbox. There is no "all": the client sends the ids it shows, so a notice that came
// meanwhile stays unread. An id that is not the user's own changes nothing. Dismissing marks as
// read too. Neither writes an audit row.
//
// The client polls a small route of the application's, which tells whether to ask for the inbox:
//
//	unread, newest, err := c.Unread()
//	return map[string]any{"latest": latest, "unread": unread, "newestNotification": newest}, err
//
// The package never deletes a notice. An application that wants the old ones gone runs a job:
//
//	limit := time.Now().AddDate(0, -6, 0).UTC().Format(time.RFC3339)
//	err := app.Run(klar.Job{Actor: "System"}, func(c *klar.Ctx[*User]) (any, error) {
//		c.NoAudit()
//		_, err := c.DB.Exec(`DELETE FROM klar_notifications WHERE dismissed_at < ?`, limit)
//		return nil, err
//	})
//
// A rule of the application's own that reads the table ("tell them once ever") forgets with the
// rows it deletes.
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
// Runs. In a change and in a Run, c.DB.Exec keeps the statement of each query text until the
// transaction ends, so a loop writes ? and arguments, never values in the text.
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
// [Ctx.WithQuery] reads a stored query string (a saved view, the filter of a bulk change)
// with the same function that reads the request's own.
//
// The names a row shows go in List.Joins, or in scalar subqueries in Columns: the list then
// counts, sorts and skips rows without them, which is what keeps the last page of a hundred
// thousand rows fast. A join that Where, Search or Sorts uses stays in From: with Joins, a
// sort by one of its columns, or by an alias of Columns, is a 500.
//
//	l := klar.List{
//		Columns: "o.id, o.number, c.name",
//		From:    "orders o",
//		Joins:   "JOIN customers c ON c.id = o.customer_id",
//		Sorts:   map[string]string{"number": "o.number"},
//		Sort:    "number", Key: "o.id",
//	}
//
// A range is two parameters read with [Ctx.Date], each a condition when it is there:
//
//	from, err1 := c.Date("from")
//	to, err2 := c.Date("to")
//	if err := errors.Join(err1, err2); err != nil {
//		return nil, err
//	}
//	if from != "" {
//		l.Where("o.placed_on >= ?", from)
//	}
//	if to != "" {
//		l.Where("o.placed_on <= ?", to)
//	}
//
// The request's dir turns every column of a sort key, and Key after it, the same way: there
// is no key that sorts one column up and the next down. For that, keep a column whose rising
// order is the order you want (a rank, a negated number: "-o.priority, o.due").
//
// Another query over the same rows, such as counts per status, reuses the list's WHERE:
//
//	cond, args, err := c.Filter(&l)
//	if err != nil {
//		return nil, err
//	}
//	rows, err := c.DB.Query("SELECT o.status, count(*) FROM "+l.From+cond+" GROUP BY o.status", args...)
//
// An export or a bulk change reads the same list whole:
//
//	var ids []int64
//	total, err := c.All(&l, 5000, func(rows *sql.Rows) error {
//		var id int64
//		err := rows.Scan(&id)
//		ids = append(ids, id)
//		return err
//	})
//
// # A list that scrolls
//
// A client list that scrolls without pages (ServerList.initScrolling) asks for blocks of 100
// rows, and its request says each block as a page too: send the query's page and pageSize, with
// sort and dir, and [Ctx.Page] answers it like any other. Send neither offset nor limit then.
// (A Klar.Table with blocks of more than 200 rows needs List.MaxPageSize.)
//
// A sum over every row that matches is one more query with [Ctx.Filter], as the counts are:
//
//	page, err := c.Page(&l, scanInvoice)
//	if err != nil {
//		return nil, err
//	}
//	cond, args, err := c.Filter(&l)
//	if err != nil {
//		return nil, err
//	}
//	var sum int64
//	err = c.DB.QueryRow("SELECT COALESCE(sum(i.amount),0) FROM "+l.From+cond, args...).Scan(&sum)
//	return struct {
//		*klar.Page
//		Sum int64 `json:"sum"`
//	}{page, sum}, err // {"items":[...],"total":812,"page":1,"pageSize":100,"sum":4711}
//
// In a GET the page (its total and items) and the sum are two reads, so a change saved between
// them is in one and not in the other. That is no matter for a list that is asked again soon.
// Where the two must agree to the last row (a statement, a balance), let the handler read
// everything in one transaction before it calls Page; a change route has one already:
//
//	tx, err := app.DB().BeginTx(c.R.Context(), &sql.TxOptions{ReadOnly: true})
//	if err != nil {
//		return nil, err
//	}
//	defer tx.Rollback()
//	c.DB = tx
//
// A live tail is different. While rows the client was told of with ServerList.rowsAdded wait at
// the top, its requests skip them: offset is moved by their number (300 becomes 303) and is then
// no page, while the query's page still says the block without them, so Ctx.Page would answer
// rows the user has already seen. A client that calls rowsAdded sends offset and limit instead,
// and the handler reads down to the block with [Ctx.All], whose total is the list's:
//
//	// offset and limit are read and bounded by the handler: 0 to 90 000, and 1 to 200
//	items, skip := []any{}, offset
//	total, err := c.All(&l, offset+limit, func(rows *sql.Rows) error {
//		if skip > 0 {
//			skip--
//			return nil
//		}
//		item, err := scanEvent(rows)
//		items = append(items, item)
//		return err
//	})
//
// All reads at most 100 000 rows, the skipped ones too, so this is for the newest part of a
// log. A list without rowsAdded, refreshed instead, needs none of it.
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
// A route that names its tenant by a text (/api/{org}/orders, a subdomain-like slug) has no
// {tenant}: Config.Tenant then gets 0, reads the text itself with c.R.PathValue("org") ("" on
// a route without it) and answers the row id of that tenant, which is what Ctx.Tenant,
// List.Tenant and klar_audit.tenant_id hold. It checks that the user may be there, and
// answers sql.ErrNoRows otherwise, as for a number.
//
// A platform route, outside every tenant, that acts on one it learns of on the way (it creates
// the tenant, or closes it) writes its audit row in that tenant's log with [Ctx.AuditIn]:
//
//	return tenant, c.AuditIn(tenant.ID, "tenant.close", "tenant", tenant.ID, tenant.Name+" closed", nil)
//
// Preferences, saved views and notifications belong to the user, not to the tenant: a person who
// works in several has one set of each. Config.Tenant is asked on their routes as on any other,
// so a closed tenant refuses them, and their audit rows carry the request's tenant.
//
// A record read by id inside a tenant is looked up with "AND tenant_id = ?" and
// c.Tenant(), and is c.NotFound() when it belongs to another: the package cannot do that.
//
// # Acting for someone else
//
// A support user who sees the application as a customer does (impersonation) is [Config].Tenant
// answering another user; an application without tenants sets it too, and answers tenant 0. Keep
// who acts for whom in a table of the application's, by the id of the real user. Never use
// [Ctx.SignIn] for it: the session would be the customer's, and so every row in the log.
//
//	Tenant: func(c *klar.Ctx[*User], tenant int64) (int64, *User, error) {
//		as, err := actingFor(c.DB, c.User.ID, c.Now()) // nil for nobody, or past its end time
//		if err != nil || as == nil {
//			return 0, c.User, err
//		}
//		as.Actor = c.User // the real user; Can answers what the customer may do
//		return 0, as, nil
//	},
//
//	func (u *User) AuditName() string {
//		if u.Actor != nil {
//			return u.Actor.Name
//		}
//		return u.Name
//	}
//
// The rest of the request follows: the route's permission, [Ctx.Require] and c.User are the
// customer's. The audit row keeps the real user: user_id is always the user of the session,
// whatever Config.Tenant answers, and user_name is the AuditName of the user it answers, so
// AuditName names the real one as above. Whom they act for has no column: put it in detail,
// with the address (Ctx.Session().Address) or the device (c.R.UserAgent()) when the log must
// show them, in one function of the application's that every handler calls instead of Audit:
//
//	func audit(c *klar.Ctx[*User], action, entity string, id int64, summary string) error {
//		detail := map[string]any{"address": c.Session().Address}
//		if c.User.Actor != nil {
//			detail["onBehalfOf"] = c.User.ID
//		}
//		return c.Audit(action, entity, id, summary, detail)
//	}
//
// The rows the package writes itself (see Tables) have no such detail.
//
// Preferences, saved views and notifications are those of the user of the session too, never the
// customer's: [Ctx.Preferences], [Ctx.Unread] and the routes read by the same id as the audit
// row. A support view that must not show or change them refuses the routes in Config.Tenant, by
// c.R.Pattern ("GET /api/notifications").
//
// Give the acting an end time, and let one past it count as nobody, as above: Config.Tenant
// answers c.User. Never answer a Problem for it: the row outlives the session, so the user
// could neither end the acting nor sign in again.
//
// A rule for every request (no changes while acting for someone) is a Problem from
// Config.Tenant, which runs after the session is read and before the permission is asked. It
// holds on every route with a session, and on the sign-in: POST /api/session and [Ctx.SignIn]
// ask Config.Tenant for the user who signs in. Only GET and DELETE /api/session set it aside
// and go on as the real user in no tenant; on an [Anyone] route the request becomes anonymous
// instead of refused. So the rule must let through the sign-in and the application's own route
// that ends the acting:
//
//	var whileActing = map[string]bool{"POST /api/session": true, "POST /api/acting/end": true}
//
//	// in Config.Tenant, when as is not nil
//	if c.R.Method != "GET" && !whileActing[c.R.Pattern] {
//		return 0, nil, c.Fail(403, "readOnly", "You cannot change anything while acting for someone.", "Du kan ikke endre noe mens du opptrer for noen andre.")
//	}
//
// In the route that ends the acting the real user is c.User.Actor, or c.User when Actor is nil
// (the acting reached its end time first). A rule about the session itself is
// [Config].SessionPolicy, asked before Config.Tenant and with the user LoadUser gave.
//
// A sign-out that must do more (end the acting, write a row about it) is a route of the
// application's own that does its work and ends with [Ctx.SignOut], and the client calls that
// route instead of DELETE /api/session. The package's route still answers, and a session may
// end with no request at all (after twelve hours, or by [EndSessions]), so nothing may depend
// on that work having run: the end time is what ends an acting nobody ended.
//
// # A proxy, a prefix, another path
//
// A change is refused (403 "forbidden") when the host of its Origin header is not the request's
// Host, port included, so a proxy in front must pass the browser's Host on as it came (nginx:
// proxy_set_header Host $http_host; its $host leaves the port out, which refuses every change
// on a site at another port than 80 or 443). Behind one that cannot, [Config].Wrap takes the header away for the one origin the
// proxy serves, which is to trust it; never do so for any origin:
//
//	Wrap: func(next http.Handler) http.Handler {
//		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
//			if r.Header.Get("Origin") == "https://orders.example.com" {
//				r.Header.Del("Origin")
//			}
//			next.ServeHTTP(w, r)
//		})
//	},
//
// A server whose proxy keeps a prefix in the path takes it off in Wrap:
//
//	mux.Handle("/orders-app/", http.StripPrefix("/orders-app", next))
//
// The client then writes the prefix itself, in its routes, its API calls and the script paths of
// index.html. The session cookie keeps Path=/ (a cookie's path keeps nothing from another
// application on the same host), and its name is Config.Name and "_session": applications on one host need
// different Names.
//
// An API whose paths are given (/calendar/v3/..., /auth/...) is made of routes under /api/ like
// any other, with the same session, permissions and checks, and Wrap maps the paths:
//
//	Wrap: func(next http.Handler) http.Handler {
//		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
//			if strings.HasPrefix(r.URL.Path, "/calendar/v3/") {
//				r = r.Clone(r.Context())
//				r.URL.Path = "/api" + r.URL.Path
//				if r.URL.RawPath != "" { // an id with an encoded slash
//					r.URL.RawPath = "/api" + r.URL.RawPath
//				}
//			}
//			next.ServeHTTP(w, r)
//		})
//	},
//
//	app.Route("GET /api/calendar/v3/users/me/calendarList", "calendar.read", listCalendars)
//
// Its errors get their shape in [Config].ErrorBody, by the prefix of r.URL.Path.
//
// # The client
//
// The module Klar.Api of the Elm package Klar speaks this server's protocol: a request with its
// Idempotency-Key, the page of a list, a Problem as a Remote.Problem or as the errors of a form,
// and the preferences, saved views and notifications above.
//
// Everything outside /api/ is the built client (Config.Files). A page (.html, and
// index.html for a deep link) is sent with Cache-Control: no-store, so Back after
// sign-out shows no data; every other file with no-cache and an ETag, so the browser asks
// and gets a 304 while the file is the same; the API with no-store. The client's text files
// go gzipped, each compressed once: an Elm main.js of 6 MB is about 1.1 MB on the wire.
//
// A path that is no file is index.html when a browser opens it as a page (its Accept names
// text/html), so /orders/12, /parts/A.1 and /users/ada@example.com all work from a link and on
// reload. To a script, an image, a stylesheet or a fetch, a missing path with a dot in its last
// segment is a 404, so a wrong /main.js never gets HTML. A path without a dot is index.html for
// every request.
//
// Every answer carries this Content-Security-Policy, which cannot be changed:
//
//	default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline';
//	img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none';
//	base-uri 'none'; form-action 'self'
//
// So a script written inside index.html does not run, nor does an on* attribute: a page with
// an inline Elm.Main.init() stays blank, with only an error in the browser's console. Scripts,
// fonts, images and API calls come from this server alone, never from another host (an image
// may also be a data: or blob: URL). Inline styles are allowed, since Klar.stylesheet is one.
// Start the client from a file of its own:
//
//	<!doctype html>
//	<html lang="en">
//	<head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Orders</title></head>
//	<body><script src="/main.js"></script><script src="/start.js"></script></body>
//	</html>
//
// main.js is what elm make writes, and start.js holds the call, with its flags if it has any:
//
//	Elm.Main.init();
//
// Klar.Api needs one: a text that no other visit has. crypto.randomUUID() alone is not enough,
// since browsers have it only on https and on localhost; website/HTTP.md has the whole file
// ("The Idempotency-Key of a write").
//
// Write the paths from the root ("/main.js", never "main.js"): the same page is served at
// /orders/12, where "main.js" would mean /orders/main.js.
//
// A handler answers a file with [File]. File.Inline lets the browser show an image, a PDF or
// a plain text in its tab; any other type is always saved.
//
// # Errors
//
// Every failure is a [Problem]: {"code","message","fields","current"} with the HTTP status.
// A handler returns one with [Ctx.Fail], [Ctx.NotFound], [Ctx.Require], [Ctx.Invalid] or
// [Fields.Err]. Any other error is logged and answered as 500 without its text.
//
// One wrong field is c.Invalid("due", en, nb); several are c.Fields() with an Add for each
// and its Err, and problems found in different places are joined with errors.Join. A
// message that is finished already (made with c.Say, or by a rule that knows the language)
// goes in as both texts: f.Add("due", text, text). c.Fail is for a refusal of the whole
// request.
//
// Whatever else the client must know goes in Problem.Extra, whose entries stand beside
// "code" in the body. The Klar client keeps the body with Remote.withBody and reads a member
// with Remote.extension:
//
//	p := c.Fail(409, "roomBusy", "The room is taken.", "Rommet er opptatt.")
//	p.Extra = map[string]any{"alternatives": rooms}
//	return nil, p
//
//	Remote.extension "alternatives" (Decode.list roomDecoder) problem -- Elm: Maybe (List Room)
//
// An API whose public spec has an error body of its own sets [Config].ErrorBody, which
// turns each Problem into that body; the status stays the Problem's (return a non-nil value).
// It gets the request too, for a server with two APIs:
//
//	ErrorBody: func(_ *http.Request, p *klar.Problem) any { // RealWorld: {"errors":{"title":["can't be blank"]}}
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
// The package keeps schema_migrations, klar_sessions, klar_idempotency, klar_audit,
// klar_preferences, klar_saved_views and klar_notifications in the application's
// database. Of klar_sessions the application may read (to list a user's sessions) user_id,
// created_at, expires_at, last_seen_at and address, and ends them with [EndSessions]:
// the moments are UTC RFC 3339; last_seen_at is the last use noted while
// [Config].SessionPolicy is set, to the minute (NULL for a session older than the column:
// read COALESCE(last_seen_at, created_at)), and address the client address of that use
// (” when none was noted). The application reads klar_audit too:
// id, at (UTC RFC 3339), user_id, user_name, action, entity, entity_id, summary, detail (JSON),
// idempotency_key and tenant_id (NULL outside a tenant; a seed of tenant data sets it).
// entity_id is the record id given to [Ctx.Audit]: a whole number, or a text for an
// application whose records have text ids, which scans it into a string. A
// text that is the plain decimal form of an int64 ("12") is stored as that number, ""
// as 0, and a text that reads as a number in any other form ("007", "1e3", " 12") is
// refused, so what is stored is what was given.
// Write to it only with [Ctx.Audit] and [Ctx.AuditIn], in a request or an [App.Run]. A seed or
// a migration may insert rows itself, since those have times of their own.
//
// The last three tables are there also when the application serves none of them:
//
//   - klar_preferences: user_id and json, an object of texts. The application may read it (the
//     language of a mail: json_extract(json,'$.locale')).
//   - klar_saved_views: user_id, list, views (a JSON array) and default_view (NULL for none).
//   - klar_notifications: id, user_id, at, kind, params (a JSON object), entity, entity_id,
//     read_at and dismissed_at (NULL until then). The application may read it (has this been told
//     already?) and set read_at (the matter is settled, so nobody needs to see the notice).
//
// Rows get into them through the routes and [Notify] alone, except in a migration or a seed,
// which may insert them itself: the tables are made before the application's first migration.
// The moments are UTC RFC 3339, as in klar_audit. The id is the order of the inbox, so notices
// are inserted oldest first (INSERT ... SELECT ... ORDER BY at, id). Preferences or views whose
// JSON is not an object or an array read as never saved. The package does not know the users
// table, so an application that deletes a user deletes that user's rows in all three.
//
// These are the actions the package writes itself, for an application that gives each action in
// its log a label:
//
//   - auth.login: a sign-in, by POST /api/session or [Ctx.SignIn]. entity "user", entity_id and
//     user_id the user who signed in. A row of the handler's own about that user whose action
//     starts with "auth." takes its place.
//   - auth.logout: a sign-out, by DELETE /api/session or [Ctx.SignOut], and each live session
//     that a change on an [Anyone] route ends. entity "user", entity_id and user_id the user of
//     the session. A session that ends by its age, by Config.SessionPolicy or by [EndSessions]
//     writes none.
//   - auth.failed: POST /api/session with a wrong password or an unknown address, or refused
//     with sql.ErrNoRows (by LoadUser, Config.SessionPolicy or Config.Tenant) or with a Problem
//     of Config.SessionPolicy, whose code is then in detail as {"code"}. entity "user", entity_id
//     0, user_id NULL and user_name empty; the address is in summary. An attempt the throttle
//     stops (429) writes none.
//   - preferences.update: PUT /api/preferences that changed something. entity "preferences",
//     entity_id and user_id the user of the session; summary is "Preferences changed" and detail
//     has a change for each key, from "" when it was not set.
//   - savedViews.update: PUT /api/saved-views/{list} that changed something. entity "savedViews",
//     entity_id 0; summary is "Saved views changed: " and the list.
//   - request.write: a change whose handler wrote no row and did not call [Ctx.NoAudit]. entity
//     "request", entity_id 0, user_id the user (NULL on an Anyone route without a session);
//     summary is the method and the path.
//   - system.write: an [App.Run] that changed rows, with a handler that did the same. entity
//     "system", entity_id 0, user_id NULL, user_name Job.Actor.
//
// A seed, which runs
// before the server, may insert the rows itself, with the same shape:
//
//	INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary)
//	VALUES('2026-12-15T09:00:00Z', NULL, 'system', 'order.import', 'order', 42, 'Order imported')
//
// at is UTC RFC 3339 (time.RFC3339 of a UTC time), user_id is NULL for the system, and
// detail ('{}' when left out) is a JSON object.
//
// A seed of many rows prepares each statement once, which halves its time. One that also
// reads as it goes (a balance, the id of a parent) runs BEGIN on a *sql.Conn, as here,
// rather than on a *sql.Tx: database/sql starts a goroutine for every query on a Tx.
//
//	conn, err := app.DB().Conn(ctx)
//	if err != nil {
//		return err
//	}
//	defer conn.Close()
//	if _, err = conn.ExecContext(ctx, "BEGIN IMMEDIATE"); err != nil {
//		return err
//	}
//	defer conn.ExecContext(context.Background(), "ROLLBACK") // fails harmlessly after COMMIT
//	insert, err := conn.PrepareContext(ctx, "INSERT INTO orders(number, customer_id) VALUES(?,?)")
//	if err != nil {
//		return err
//	}
//	defer insert.Close()
//	for _, o := range orders {
//		if _, err = insert.ExecContext(ctx, o.Number, o.Customer); err != nil {
//			return err
//		}
//	}
//	_, err = conn.ExecContext(ctx, "COMMIT")
//	return err
//
// Every insert looks up the row each of its foreign keys points at. A seed that must insert in
// any order (a row before the one it points at) turns that off on its connection, before BEGIN,
// since the PRAGMA does nothing inside a transaction:
//
//	if _, err = conn.ExecContext(ctx, "PRAGMA foreign_keys=OFF"); err != nil {
//		return err
//	}
//	// Above the defer of ROLLBACK, so it runs after it and before conn goes back to the pool.
//	defer conn.ExecContext(context.Background(), "PRAGMA foreign_keys=ON")
//
// and checks the whole database before COMMIT, since nothing else will:
//
//	var broken int
//	if err = conn.QueryRowContext(ctx, "SELECT count(*) FROM pragma_foreign_key_check").Scan(&broken); err != nil {
//		return err
//	}
//	if broken > 0 {
//		return fmt.Errorf("seed: %d foreign keys point at no row", broken)
//	}
//
// Do not expect much speed of it: it saves about half a microsecond a key, and the check takes
// most of that back (100 000 rows of three keys: 0.22 s with the keys on, 0.08 s with them off
// and 0.09 s for the check).
//
// The package keeps no statistics of the application's tables, so SQLite chooses between two
// indexes by their shape, not by the data: a status nearly every row has can win over a
// customer with ten. When a query is slow for that reason, run this once, after the seed or a
// large import and outside any transaction, before trying INDEXED BY:
//
//	_, err := app.DB().Exec("ANALYZE")
//
// (200 000 orders, nearly all open, those of one customer: 450 ms before, 0.7 ms after.) From
// then on plans follow the data as it was that day, in klartest.Scans too, so a test that calls
// Scans runs ANALYZE only when the application does, and on data of the same shape. The first
// ANALYZE reaches every connection of the running server; a later one reaches the others only
// when the server starts again.
//
// A database migrated before the package, with a table migrations of versions 1 to n, is
// taken over on the first Open; the old table stays as migrations_before_klar. So is one whose
// own table is called schema_migrations, rebuilt in place when its shape is not the package's
// (see [Migration]).
//
// A function of the application's own for SQL (a case folding that knows æ, ø and å, in an
// index or a WHERE) is registered with the driver before [Open], and every connection of the
// package then has it. Once it is in an index, every program that writes to the table needs it:
//
//	import "modernc.org/sqlite"
//
//	func init() {
//		sqlite.MustRegisterDeterministicScalarFunction("fold", 1, fold)
//	}
//
// Users need an int64 id: sessions, idempotency keys and the audit trail hold it. An application
// that knows people by e-mail address changes none of its tables for that. One migration makes
// the ids, and every new user gets a row with its record:
//
//	CREATE TABLE accounts(id INTEGER PRIMARY KEY AUTOINCREMENT, email TEXT NOT NULL UNIQUE);
//	INSERT INTO accounts(email) SELECT email FROM users ORDER BY email;
//
// Credentials answers the id of the address, LoadUser reads the user by the id, address and all,
// and a handler goes on using c.User.Email. An address that changes is changed in accounts too,
// and the id stays.
//
// # Tests
//
// An App is an http.Handler, so a test serves it with net/http/httptest on a database in
// t.TempDir(). The package klartest has the two checks every application wants: Hits lists
// the routes no test has called, and Scans names the tables a list reads from end to end. The
// routes of ServePreferences, ServeViews and ServeNotifications are the application's in this:
// each needs a call from one of its tests.
package klar
