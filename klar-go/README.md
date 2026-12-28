# klar-go

The server half of a [Klar](../README.md) application, in Go: one SQLite file and one HTTP server. The package owns
sign-in and sessions, a permission per route, one transaction per change, replay of a repeated write
(`Idempotency-Key`), the audit trail, lists, the error body in English and Norwegian, and each person's preferences,
saved views and notifications. The application owns its tables, its users and its handlers.

The guide is [doc.go](doc.go). The Elm side is `Klar.Api`, shown in
[HTTP.md, "A klar-go server"](../website/HTTP.md#a-klar-go-server). An application to copy from is [Ledger](../apps/ledger/README.md).

## A complete server

`main.go`, in a folder of its own:

```go
package main

import (
	"database/sql"
	"log"
	"net"
	"net/http"
	"os"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type User struct{ Name, Role string }

func (u *User) Can(permission string) bool { return u.Role == "admin" || permission == "order.read" }
func (u *User) AuditName() string          { return u.Name }

type Order struct {
	ID       int64  `json:"id"`
	Customer string `json:"customer"`
	Status   string `json:"status"`
}

var migrations = []klar.Migration{{Version: 1, Name: "orders", SQL: `
CREATE TABLE users(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL, password_hash TEXT NOT NULL);
CREATE TABLE orders(id INTEGER PRIMARY KEY, customer TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'open');`}}

func main() {
	app, err := klar.Open(klar.Config[*User]{
		Name: "orders", Database: "orders.sqlite", Migrations: migrations,
		Files: os.DirFS("public"), // the built client: index.html, start.js and main.js
		LoadUser: func(db klar.DB, id int64) (*User, error) {
			u := &User{}
			return u, db.QueryRow(`SELECT name, role FROM users WHERE id=?`, id).Scan(&u.Name, &u.Role)
		},
		Credentials: func(db klar.DB, email string) (id int64, hash string, err error) {
			err = db.QueryRow(`SELECT id, password_hash FROM users WHERE email=?`, email).Scan(&id, &hash)
			return id, hash, err
		},
		Session: func(c *klar.Ctx[*User]) (any, error) {
			preferences, err := c.Preferences()
			return map[string]any{"name": c.User.Name, "preferences": preferences}, err
		},
	})
	must(err)
	_, err = app.DB().Exec(`INSERT OR IGNORE INTO users VALUES(1,'ada@example.com','Ada','admin',?)`, klar.HashPassword("orders-demo"))
	must(err)
	app.ServePreferences(nil)
	app.ServeViews("orders")
	app.ServeNotifications()
	app.Route("GET /api/orders", "order.read", listOrders)
	app.Route("POST /api/orders", "order.write", createOrder)
	l, err := net.Listen("tcp", "127.0.0.1:8099")
	must(err)
	log.Printf("http://%s", l.Addr())
	must(app.Serve(l))
}

func must(err error) {
	if err != nil {
		log.Fatal(err)
	}
}

func listOrders(c *klar.Ctx[*User]) (any, error) {
	status, err := c.Values("status", "open", "packed")
	if err != nil {
		return nil, err
	}
	l := klar.List{Columns: "id, customer, status", From: "orders", Key: "id", Sort: "customer",
		Sorts: map[string]string{"customer": "customer", "status": "status"}}
	l.Search(c.Param("q"), "customer")
	klar.In(&l, "status", status)
	return c.Page(&l, func(rows *sql.Rows) (any, error) {
		var o Order
		return &o, rows.Scan(&o.ID, &o.Customer, &o.Status)
	})
}

func createOrder(c *klar.Ctx[*User]) (any, error) {
	var in struct{ Customer string }
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Customer == "" {
		return nil, c.Invalid("customer", "Choose a customer.", "Velg en kunde.")
	}
	o := Order{Customer: in.Customer, Status: "open"}
	if err := c.DB.QueryRow(`INSERT INTO orders(customer) VALUES(?) RETURNING id`, in.Customer).Scan(&o.ID); err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return o, c.Audit("order.create", "order", o.ID, "Order for "+in.Customer, nil)
}
```

Run it with Go 1.26 or newer; the path in `-replace` leads from the folder to `klar-go` in your checkout:

```sh
go mod init orders
go mod edit -require=github.com/davidtoska/elm-klar/klar-go@v0.0.0 -replace=github.com/davidtoska/elm-klar/klar-go=../elm-klar/klar-go
go mod tidy
go run .     # then POST /api/session with {"email":"ada@example.com","password":"orders-demo"}
```
