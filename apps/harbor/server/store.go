package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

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
	ID    string `json:"id"`
	Name  string `json:"name"`
	Role  string `json:"role"`
	Org   string `json:"org"`
	Scope string `json:"scope"`
}

type Problem struct {
	Status  int               `json:"-"`
	Code    string            `json:"code"`
	Message string            `json:"message"`
	Fields  map[string]string `json:"fields"`
	Current *Record           `json:"current,omitempty"`
}

func (p *Problem) Error() string { return p.Message }
func fail(status int, code, message string) error {
	return &Problem{Status: status, Code: code, Message: message, Fields: map[string]string{}}
}
func invalid(field, message string) error {
	return &Problem{Status: 422, Code: "validation", Message: message, Fields: map[string]string{field: message}}
}

type Store struct{ db *sql.DB }
type DB interface {
	Exec(string, ...any) (sql.Result, error)
	Query(string, ...any) (*sql.Rows, error)
	QueryRow(string, ...any) *sql.Row
}

func openStore(path string) (*Store, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", path+"?_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_txlock=immediate")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(4)
	_, err = db.Exec(`PRAGMA foreign_keys=ON; PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000;
CREATE TABLE IF NOT EXISTS migrations(version INTEGER PRIMARY KEY);
CREATE TABLE IF NOT EXISTS organizations(id TEXT PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS memberships(org TEXT REFERENCES organizations(id), actor TEXT, name TEXT NOT NULL, role TEXT NOT NULL, scope TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(org,actor));
CREATE TABLE IF NOT EXISTS sessions(token TEXT PRIMARY KEY, org TEXT NOT NULL, actor TEXT NOT NULL, expires TEXT NOT NULL, FOREIGN KEY(org,actor) REFERENCES memberships(org,actor));
CREATE TABLE IF NOT EXISTS records(id TEXT PRIMARY KEY, org TEXT NOT NULL REFERENCES organizations(id), kind TEXT NOT NULL, title TEXT NOT NULL, status TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>0), customer TEXT NOT NULL DEFAULT '', supplier TEXT NOT NULL DEFAULT '', parent TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL, updated TEXT NOT NULL, data TEXT NOT NULL CHECK(json_valid(data)));
CREATE INDEX IF NOT EXISTS records_query ON records(org,kind,status,title,id);
CREATE INDEX IF NOT EXISTS records_parent ON records(org,parent);
CREATE INDEX IF NOT EXISTS records_customer ON records(org,customer,kind);
CREATE TABLE IF NOT EXISTS versions(record TEXT REFERENCES records(id), revision INTEGER, snapshot TEXT NOT NULL, PRIMARY KEY(record,revision));
CREATE TABLE IF NOT EXISTS commands(org TEXT, actor TEXT, id TEXT, hash TEXT NOT NULL, outcome TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(org,actor,id));
CREATE TABLE IF NOT EXISTS audit(id INTEGER PRIMARY KEY, org TEXT NOT NULL, actor TEXT NOT NULL, command TEXT NOT NULL, action TEXT NOT NULL, record TEXT NOT NULL, revision INTEGER NOT NULL, at TEXT NOT NULL, origin TEXT NOT NULL, summary TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS audit_record ON audit(org,record,id);
CREATE TABLE IF NOT EXISTS movements(id TEXT PRIMARY KEY, org TEXT NOT NULL, batch TEXT NOT NULL REFERENCES records(id), record TEXT NOT NULL REFERENCES records(id), quantity INTEGER NOT NULL, reason TEXT NOT NULL, at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS movements_batch ON movements(org,batch);
CREATE TABLE IF NOT EXISTS reservations(id TEXT PRIMARY KEY, org TEXT NOT NULL, batch TEXT NOT NULL REFERENCES records(id), order_id TEXT NOT NULL REFERENCES records(id), quantity INTEGER NOT NULL CHECK(quantity>=0), UNIQUE(batch,order_id));
CREATE TABLE IF NOT EXISTS drafts(org TEXT, actor TEXT, record TEXT, action TEXT, revision INTEGER NOT NULL, fields TEXT NOT NULL, updated TEXT NOT NULL, PRIMARY KEY(org,actor,record,action));
CREATE TABLE IF NOT EXISTS preferences(org TEXT, actor TEXT, locale TEXT NOT NULL, density TEXT NOT NULL, PRIMARY KEY(org,actor), FOREIGN KEY(org,actor) REFERENCES memberships(org,actor));
CREATE TABLE IF NOT EXISTS files(id TEXT PRIMARY KEY, org TEXT NOT NULL, record TEXT NOT NULL REFERENCES records(id), name TEXT NOT NULL, content_type TEXT NOT NULL, body BLOB NOT NULL, created_by TEXT NOT NULL, at TEXT NOT NULL);
INSERT OR IGNORE INTO migrations VALUES(1);`)
	if err != nil {
		db.Close()
		return nil, err
	}
	return &Store{db}, nil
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

func scanRecord(row interface{ Scan(...any) error }) (Record, error) {
	var r Record
	var data string
	err := row.Scan(&r.ID, &r.Org, &r.Kind, &r.Title, &r.Status, &r.Revision, &r.Customer, &r.Supplier, &r.Parent, &r.CreatedBy, &r.Updated, &data)
	if err == nil {
		err = json.Unmarshal([]byte(data), &r.Data)
	}
	return r, err
}
func getRecord(db DB, org, id string) (Record, error) {
	r, err := scanRecord(db.QueryRow(`SELECT `+recordColumns+` FROM records WHERE org=? AND id=?`, org, id))
	if errors.Is(err, sql.ErrNoRows) {
		return r, fail(404, "notFound", "This record is unavailable in your workspace.")
	}
	return r, err
}
func recordsWhere(db DB, where string, args ...any) ([]Record, error) {
	rows, err := db.Query(`SELECT `+recordColumns+` FROM records WHERE `+where, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Record{}
	for rows.Next() {
		r, err := scanRecord(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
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
		return fail(409, "conflict", "The record changed. Review the current revision before saving.")
	}
	_, err = db.Exec(`INSERT INTO versions VALUES(?,?,?)`, r.ID, r.Revision, encoded(r))
	return err
}
func appendAudit(db DB, a Actor, command, action string, r Record, summary string) error {
	_, err := db.Exec(`INSERT INTO audit(org,actor,command,action,record,revision,at,origin,summary) VALUES(?,?,?,?,?,?,?,?,?)`, a.Org, a.ID, command, action, r.ID, r.Revision, now(), "human", summary)
	return err
}
func requireRole(a Actor, roles ...string) error {
	if !contains(roles, a.Role) {
		return fail(403, "forbidden", "Your current role cannot perform this action.")
	}
	return nil
}
func canRead(a Actor, r Record) bool {
	if a.Org != r.Org {
		return false
	}
	switch a.Role {
	case "customer":
		return r.Customer == a.Scope && contains([]string{"customers", "requests", "quotations", "orders", "order-changes", "shipments", "returns", "incidents", "invoices", "documents", "attachments"}, r.Kind) && (r.Kind != "quotations" || contains([]string{"sent", "accepted"}, r.Status)) && (r.Kind != "orders" || r.Status != "draft") && (r.Kind != "order-changes" || contains([]string{"awaiting customer", "accepted", "rejected"}, r.Status)) && (r.Kind != "documents" || str(r.Data, "visibility") == "customer") && (r.Kind != "invoices" || str(r.Data, "direction") == "customer")
	case "supplier":
		return r.Supplier == a.Scope && contains([]string{"suppliers", "rfqs", "offers", "purchases", "documents", "attachments"}, r.Kind) && (r.Kind != "purchases" || contains([]string{"placed", "acknowledged", "delayed", "partially received", "received"}, r.Status)) && (r.Kind != "documents" || str(r.Data, "visibility") == "supplier")
	default:
		return true
	}
}
func projected(a Actor, r Record) Record {
	r.Data = clone(r.Data)
	if a.Role == "customer" || a.Role == "supplier" || a.Role == "warehouse" {
		for _, k := range []string{"cost", "margin", "internalNotes", "offers", "proposal", "snapshot", "prompt", "supplierCost"} {
			delete(r.Data, k)
		}
		lines := objects(r.Data, "lines")
		for _, l := range lines {
			delete(l, "cost")
			delete(l, "margin")
		}
		if _, ok := r.Data["lines"]; ok {
			r.Data["lines"] = lines
		}
	}
	if a.Role == "customer" {
		r.Supplier = ""
		delete(r.Data, "supplier")
		delete(r.Data, "purchase")
	}
	return r
}
func authorized(db DB, a Actor, id string) (Record, error) {
	r, e := getRecord(db, a.Org, id)
	if e == nil && !canRead(a, r) {
		e = fail(404, "notFound", "This record is unavailable in your workspace.")
	}
	return r, e
}
func positive(fields map[string]string, k string, max int64) (int64, error) {
	v, e := strconv.ParseInt(fields[k], 10, 64)
	if e != nil || v < 1 || v > max {
		return 0, invalid(k, fmt.Sprintf("Enter a whole number from 1 to %d.", max))
	}
	return v, nil
}
func nonnegative(fields map[string]string, k string, max int64) (int64, error) {
	if fields[k] == "" {
		return 0, nil
	}
	v, e := strconv.ParseInt(fields[k], 10, 64)
	if e != nil || v < 0 || v > max {
		return 0, invalid(k, fmt.Sprintf("Enter a whole number from 0 to %d.", max))
	}
	return v, nil
}
func required(fields map[string]string, k string) (string, error) {
	v := fields[k]
	if strings.TrimSpace(v) == "" {
		return "", invalid(k, "This field is required.")
	}
	if len(v) > 100000 {
		return "", invalid(k, "This value is too long.")
	}
	return v, nil
}
func dateValue(fields map[string]string, k string) (string, error) {
	v, e := required(fields, k)
	if e != nil {
		return "", e
	}
	if _, e = time.Parse("2006-01-02", v); e != nil {
		return "", invalid(k, "Use a date in YYYY-MM-DD format.")
	}
	return v, nil
}

// conflictWith answers 409 `conflict` with the target as the actor may see it now.
func conflictWith(a Actor, current Record, message string) error {
	p := projected(a, current)
	return &Problem{Status: 409, Code: "conflict", Message: message, Fields: map[string]string{}, Current: &p}
}
