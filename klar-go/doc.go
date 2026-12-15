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
// The package serves these routes itself: GET /api/health, POST /api/session (sign in with
// {"email","password"}), GET /api/session and DELETE /api/session.
//
// # Lists
//
// A [List] is the server side of a table: its columns, joins, conditions and sort keys.
// [Ctx.Page] answers one page of it for the client; [Ctx.All] runs the same list with the
// request's sort and no paging, at most 100 000 rows, for an export or a bulk action.
//
//	var ids []int64
//	total, err := c.All(&l, 5000, func(rows *sql.Rows) error {
//		var id int64
//		err := rows.Scan(&id)
//		ids = append(ids, id)
//		return err
//	})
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
// # Tables
//
// The package keeps schema_migrations, klar_sessions, klar_idempotency and klar_audit in the
// application's database. Only klar_audit is for the application to read: id, at (UTC
// RFC 3339), user_id, user_name, action, entity, entity_id, summary, detail (JSON) and
// idempotency_key. Write to it only with [Ctx.Audit].
package klar
