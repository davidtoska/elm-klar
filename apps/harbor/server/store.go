package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strconv"
	"strings"
	"sync"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
	_ "modernc.org/sqlite"
)

type Object map[string]any

type Record struct {
	ID        string `json:"id"`
	Org       string `json:"org"`
	Kind      string `json:"kind"`
	Title     string `json:"title"`
	Status    string `json:"status"`
	Revision  int    `json:"revision"`
	Customer  string `json:"customer"`
	Supplier  string `json:"supplier"`
	Parent    string `json:"parent"`
	CreatedBy string `json:"createdBy"`
	Updated   string `json:"updated"`
	Data      Object `json:"data"`
}

type Actor struct {
	UID   int64  `json:"-"` // the membership's rowid: the klar-go session's user id
	ID    string `json:"id"`
	Name  string `json:"name"`
	Role  string `json:"role"`
	Org   string `json:"org"`
	Scope string `json:"scope"`
}

// Problem is klar-go's error body: {code, message, fields, current} with the HTTP status.
type Problem = klar.Problem

func fail(status int, code, message string) error {
	return &Problem{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}
func invalid(field, message string) error {
	return &Problem{Status: 422, Code: "validation", Message: message, Fields: map[string]string{field: message}}
}

type Store struct {
	db         *sql.DB
	app        *klar.App[*Member]
	demo       bool      // --demo: set by newServer
	throttle   *throttle // failed sign-ins per organisation and address
	routesOnce sync.Once
	server     *Server      // the last newServer: the handlers' receiver
	files      *clientFiles // the built client, set by newServer
}
type DB interface {
	Exec(string, ...any) (sql.Result, error)
	Query(string, ...any) (*sql.Rows, error)
	QueryRow(string, ...any) *sql.Row
}

// openStore opens (and migrates) the database file. An empty or missing file is migrated from
// nothing; the learning database is refused untouched; any other file is migrated forward.
func openStore(path string) (*Store, error) {
	if err := prepareDirectory(path); err != nil {
		return nil, err
	}
	if err := checkDatabaseFile(path); err != nil {
		return nil, err
	}
	store := &Store{throttle: &throttle{failed: map[string][]time.Time{}}, files: &clientFiles{}}
	// klar-go opens the file (WAL, _txlock=immediate, four connections), runs the migrations
	// and keeps the sessions.
	app, err := klar.Open(klar.Config[*Member]{
		Name:       "harbor",
		Database:   path,
		Migrations: klarMigrations(),
		Files:      store.files,
		Now:        func() time.Time { return clock() },
		LoadUser:   loadMember,
		// Sign-in needs the organisation besides the address, so it is Harbor's own route
		// (POST /api/v1/session) calling Ctx.SignIn; the package's POST /api/session finds nobody.
		Credentials: func(klar.DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
		Session: func(c *klar.Ctx[*Member]) (any, error) {
			return store.sessionFor(c.R, c.User.Actor)
		},
		Tenant: memberTenant,
	})
	if err != nil {
		return nil, err
	}
	store.app, store.db = app, app.DB()
	if err = backfillProjection(store.db); err != nil {
		app.Close()
		return nil, err
	}
	return store, nil
}

func newID(prefix string) string {
	var b [12]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	return prefix + "_" + hex.EncodeToString(b[:])
}
func now() string { return clock().UTC().Format(time.RFC3339Nano) }
func encoded(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return string(b)
}
func str(o Object, k string) string { s, _ := o[k].(string); return s }
func num(o Object, k string) int64 {
	switch v := o[k].(type) {
	case int:
		return int64(v)
	case int64:
		return v
	case float64:
		return int64(v)
	case json.Number:
		n, _ := v.Int64()
		return n
	}
	return 0
}
func objects(o Object, k string) []Object {
	items := []Object{}
	switch a := o[k].(type) {
	case []Object:
		return a
	case []any:
		for _, v := range a {
			if x, ok := v.(map[string]any); ok {
				items = append(items, Object(x))
			}
		}
	}
	return items
}
func stringsIn(o Object, k string) []string {
	items := []string{}
	switch a := o[k].(type) {
	case []string:
		return a
	case []any:
		for _, v := range a {
			if s, ok := v.(string); ok {
				items = append(items, s)
			}
		}
	}
	return items
}
func contains(items []string, s string) bool {
	for _, x := range items {
		if x == s {
			return true
		}
	}
	return false
}
func clone(o Object) Object { var n Object; _ = json.Unmarshal([]byte(encoded(o)), &n); return n }

const recordColumns = `id,org,kind,title,status,revision,customer,supplier,parent,created_by,updated,data`

func scanRecord(row interface{ Scan(...any) error }) (leanRecord, error) {
	var r leanRecord
	var data string
	c := &r.columns
	err := row.Scan(&r.ID, &r.Org, &r.Kind, &r.Title, &r.Status, &r.Revision, &r.Customer, &r.Supplier, &r.Parent, &r.CreatedBy, &r.Updated, &data,
		&c.number, &c.date, &c.currency, &c.owner, &c.warehouse, &c.product, &c.category, &c.amount)
	if err == nil {
		err = json.Unmarshal([]byte(data), &r.Data)
	}
	return r, err
}

// readColumns are the columns a record is read with: its own and those of a lean document (lean.go).
const readColumns = recordColumns + `,` + leanColumnNames

func getRecord(db DB, org, id string) (Record, error) {
	r, err := scanRecord(db.QueryRow(`SELECT `+readColumns+` FROM records WHERE org=? AND id=?`, org, id))
	if errors.Is(err, sql.ErrNoRows) {
		return r.Record, fail(404, "notFound", say("This record is unavailable in your workspace.", "Denne posten er ikke tilgjengelig i arbeidsområdet ditt."))
	}
	if err == nil {
		list := []leanRecord{r}
		err = hydrateAll(db, list)
		r = list[0]
	}
	return r.Record, err
}

// leanRecordsWhere reads records as stored, with the columns their documents are put back from.
func leanRecordsWhere(db DB, where string, args ...any) ([]leanRecord, error) {
	rows, err := db.Query(`SELECT `+readColumns+` FROM records WHERE `+where, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []leanRecord{}
	for rows.Next() {
		r, err := scanRecord(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func recordsWhere(db DB, where string, args ...any) ([]Record, error) {
	list, err := leanRecordsWhere(db, where, args...)
	if err != nil {
		return nil, err
	}
	if err = hydrateAll(db, list); err != nil {
		return nil, err
	}
	out := make([]Record, len(list))
	for i := range list {
		out[i] = list[i].Record
	}
	return out, nil
}
func insertRecord(db DB, r *Record) error {
	if r.ID == "" {
		r.ID = newID(r.Kind)
	}
	r.Revision = 1
	r.Updated = now()
	if r.Data == nil {
		r.Data = Object{}
	}
	_, err := db.Exec(`INSERT INTO records(`+recordColumns+`) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`, r.ID, r.Org, r.Kind, r.Title, r.Status, r.Revision, r.Customer, r.Supplier, r.Parent, r.CreatedBy, r.Updated, encoded(r.Data))
	if err != nil {
		return err
	}
	if err = project(db, r); err != nil {
		return err
	}
	_, err = db.Exec(`INSERT INTO versions VALUES(?,?,?)`, r.ID, r.Revision, encoded(r))
	return err
}
func saveRecord(db DB, r *Record) error {
	r.Revision++
	r.Updated = now()
	result, err := db.Exec(`UPDATE records SET title=?,status=?,revision=?,customer=?,supplier=?,parent=?,updated=?,data=? WHERE id=? AND org=? AND revision=?`, r.Title, r.Status, r.Revision, r.Customer, r.Supplier, r.Parent, r.Updated, encoded(r.Data), r.ID, r.Org, r.Revision-1)
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n != 1 {
		return fail(409, "conflict", say("The record changed. Review the current revision before saving.", "Posten er endret. Se over den gjeldende versjonen før du lagrer."))
	}
	if err = project(db, r); err != nil {
		return err
	}
	_, err = db.Exec(`INSERT INTO versions VALUES(?,?,?)`, r.ID, r.Revision, encoded(r))
	return err
}
func requireRole(a Actor, roles ...string) error {
	if !contains(roles, a.Role) {
		return fail(403, "forbidden", say("Your current role cannot perform this action.", "Rollen du har nå, kan ikke utføre denne handlingen."))
	}
	return nil
}
func canRead(a Actor, r Record) bool {
	if a.Org != r.Org {
		return false
	}
	if r.Kind == "notifications" {
		return str(r.Data, "owner") == a.ID
	}
	switch a.Role {
	case "customer":
		return r.Customer == a.Scope && contains([]string{"customers", "requests", "quotations", "orders", "order-changes", "shipments", "returns", "incidents", "invoices", "credits", "documents", "attachments"}, r.Kind) && (r.Kind != "credits" || r.Status == "posted") && (r.Kind != "quotations" || contains([]string{"sent", "accepted"}, r.Status)) && (r.Kind != "orders" || r.Status != "draft") && (r.Kind != "order-changes" || contains([]string{"awaiting customer", "accepted", "rejected"}, r.Status)) && (r.Kind != "documents" || str(r.Data, "visibility") == "customer") && (r.Kind != "invoices" || str(r.Data, "direction") == "customer")
	case "supplier":
		return (r.Supplier == a.Scope || (r.Kind == "rfqs" && contains(stringsIn(r.Data, "invited"), a.Scope))) && contains([]string{"suppliers", "rfqs", "offers", "purchases", "documents", "attachments"}, r.Kind) && (r.Kind != "purchases" || contains([]string{"placed", "acknowledged", "delayed", "partially received", "received"}, r.Status)) && (r.Kind != "documents" || str(r.Data, "visibility") == "supplier")
	default:
		return true
	}
}
func projected(a Actor, r Record) Record {
	r.Data = clone(r.Data)
	outside := a.Role == "customer" || a.Role == "supplier" || a.Role == "warehouse"
	if !can(a, "margin.read") && (outside || r.Kind != "purchases") {
		r.Data = Object(withoutCosts(r.Data).(map[string]any))
	}
	if outside {
		for _, k := range []string{"internalNotes", "offers", "proposal", "snapshot", "prompt"} {
			delete(r.Data, k)
		}
	}
	if a.Role == "supplier" && r.Kind == "rfqs" && r.Supplier == "" {
		// Who else was asked, for whom, and who won is the buyer's.
		r.Parent, r.Customer = "", ""
		for _, k := range []string{"invited", "order", "offer", "awardedTo", "purchase", "selectionReason", "closeReason"} {
			delete(r.Data, k)
		}
	}
	if a.Role == "supplier" && r.Kind == "purchases" {
		// Whom the goods are for, and how the purchase was decided, is the buyer's.
		r.Parent, r.Customer, r.Title = "", "", outsideTitle(a, r.Kind, "", r.Title)
		for _, k := range []string{"order", "approval", "approvedBy", "approvedRevision", "submittedBy", "requestedBy", "overlimit", "reviewReason", "returnedBy", "returnedAt"} {
			delete(r.Data, k)
		}
	}
	if a.Role == "customer" {
		r.Supplier = ""
		delete(r.Data, "supplier")
		delete(r.Data, "purchase")
		if r.Kind == "credits" {
			delete(r.Data, "approval")
		}
		if r.Kind == "customers" {
			delete(r.Data, "notes") // what the staff writes to each other about the customer
		}
		if r.Kind == "incidents" {
			// The quality team's working notes, and how grave it finds the matter, are its own.
			r.Data = Object{"number": str(r.Data, "number"), "reportedAt": str(r.Data, "reportedAt")}
		}
	}
	return r
}

// outsideTitle is the title of a purchase for its supplier. Purchases made before numbers stood first were
// titled after the customer's order and request, which the supplier is told nothing about.
func outsideTitle(a Actor, kind, number, title string) string {
	if a.Role != "supplier" || kind != "purchases" || titleNumber.MatchString(title) {
		return title
	}
	return firstNonEmpty(number, say("Purchase", "Innkjøp"))
}

func authorized(db DB, a Actor, id string) (Record, error) {
	r, e := getRecord(db, a.Org, id)
	if e == nil && !canRead(a, r) {
		e = fail(404, "notFound", say("This record is unavailable in your workspace.", "Denne posten er ikke tilgjengelig i arbeidsområdet ditt."))
	}
	return r, e
}
func positive(fields map[string]string, k string, max int64) (int64, error) {
	v, e := strconv.ParseInt(fields[k], 10, 64)
	if e != nil || v < 1 || v > max {
		return 0, invalid(k, sayf("Enter a whole number from 1 to %d.", "Skriv et helt tall fra 1 til %d.", max))
	}
	return v, nil
}
func nonnegative(fields map[string]string, k string, max int64) (int64, error) {
	if fields[k] == "" {
		return 0, nil
	}
	v, e := strconv.ParseInt(fields[k], 10, 64)
	if e != nil || v < 0 || v > max {
		return 0, invalid(k, sayf("Enter a whole number from 0 to %d.", "Skriv et helt tall fra 0 til %d.", max))
	}
	return v, nil
}
func required(fields map[string]string, k string) (string, error) {
	v := fields[k]
	if strings.TrimSpace(v) == "" {
		return "", invalid(k, say("This field is required.", "Feltet må fylles ut."))
	}
	if len(v) > maxLength(k) {
		return "", invalid(k, say("This value is too long.", "Verdien er for lang."))
	}
	return v, nil
}
func dateValue(fields map[string]string, k string) (string, error) {
	v, e := required(fields, k)
	if e != nil {
		return "", e
	}
	if _, e = time.Parse("2006-01-02", v); e != nil {
		return "", invalid(k, say("Use a date in YYYY-MM-DD format.", "Bruk en dato på formen ÅÅÅÅ-MM-DD."))
	}
	return v, nil
}

// conflictWith answers 409 `conflict` with the target as the actor may see it now.
func conflictWith(a Actor, current Record, message string) error {
	p := projected(a, current)
	return &Problem{Status: 409, Code: "conflict", Message: message, Fields: map[string]string{}, Current: &p}
}
