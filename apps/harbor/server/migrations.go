package main

import (
	"database/sql"
	"errors"
	"os"
	"path/filepath"
)

// A migration is one SQL script run in its own transaction. The list only grows at the end: a
// committed migration is never edited, because a developer's database file already has it
// (COMMON 1.3). Version 1 is the schema of the learning build with `meta` added; version 2 is
// the identity of H3 (email, password, warehouses, approval limit, preferences as JSON, the
// organisation's zone).
type migration struct {
	version int
	name    string
	sql     string
}

var migrationList = []migration{
	{1, "baseline", `
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE organizations(id TEXT PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE memberships(org TEXT REFERENCES organizations(id), actor TEXT, name TEXT NOT NULL, role TEXT NOT NULL, scope TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(org,actor));
CREATE TABLE sessions(token TEXT PRIMARY KEY, org TEXT NOT NULL, actor TEXT NOT NULL, expires TEXT NOT NULL, FOREIGN KEY(org,actor) REFERENCES memberships(org,actor));
CREATE TABLE records(id TEXT PRIMARY KEY, org TEXT NOT NULL REFERENCES organizations(id), kind TEXT NOT NULL, title TEXT NOT NULL, status TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>0), customer TEXT NOT NULL DEFAULT '', supplier TEXT NOT NULL DEFAULT '', parent TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL, updated TEXT NOT NULL, data TEXT NOT NULL CHECK(json_valid(data)));
CREATE INDEX records_query ON records(org,kind,status,title,id);
CREATE INDEX records_parent ON records(org,parent);
CREATE INDEX records_customer ON records(org,customer,kind);
CREATE TABLE versions(record TEXT REFERENCES records(id), revision INTEGER, snapshot TEXT NOT NULL, PRIMARY KEY(record,revision));
CREATE TABLE commands(org TEXT, actor TEXT, id TEXT, hash TEXT NOT NULL, outcome TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(org,actor,id));
CREATE TABLE audit(id INTEGER PRIMARY KEY, org TEXT NOT NULL, actor TEXT NOT NULL, command TEXT NOT NULL, action TEXT NOT NULL, record TEXT NOT NULL, revision INTEGER NOT NULL, at TEXT NOT NULL, origin TEXT NOT NULL, summary TEXT NOT NULL);
CREATE INDEX audit_record ON audit(org,record,id);
CREATE TABLE movements(id TEXT PRIMARY KEY, org TEXT NOT NULL, batch TEXT NOT NULL REFERENCES records(id), record TEXT NOT NULL REFERENCES records(id), quantity INTEGER NOT NULL, reason TEXT NOT NULL, at TEXT NOT NULL);
CREATE INDEX movements_batch ON movements(org,batch);
CREATE TABLE reservations(id TEXT PRIMARY KEY, org TEXT NOT NULL, batch TEXT NOT NULL REFERENCES records(id), order_id TEXT NOT NULL REFERENCES records(id), quantity INTEGER NOT NULL CHECK(quantity>=0), UNIQUE(batch,order_id));
CREATE TABLE drafts(org TEXT, actor TEXT, record TEXT, action TEXT, revision INTEGER NOT NULL, fields TEXT NOT NULL, updated TEXT NOT NULL, PRIMARY KEY(org,actor,record,action));
CREATE TABLE preferences(org TEXT, actor TEXT, locale TEXT NOT NULL, density TEXT NOT NULL, PRIMARY KEY(org,actor), FOREIGN KEY(org,actor) REFERENCES memberships(org,actor));
CREATE TABLE files(id TEXT PRIMARY KEY, org TEXT NOT NULL, record TEXT NOT NULL REFERENCES records(id), name TEXT NOT NULL, content_type TEXT NOT NULL, body BLOB NOT NULL, created_by TEXT NOT NULL, at TEXT NOT NULL);`},
	{2, "identity", `
ALTER TABLE organizations ADD COLUMN org_number TEXT NOT NULL DEFAULT '';
ALTER TABLE organizations ADD COLUMN base_currency TEXT NOT NULL DEFAULT 'NOK';
ALTER TABLE organizations ADD COLUMN zone TEXT NOT NULL DEFAULT 'Europe/Oslo';
ALTER TABLE memberships ADD COLUMN email TEXT NOT NULL DEFAULT '';
ALTER TABLE memberships ADD COLUMN title TEXT NOT NULL DEFAULT '';
ALTER TABLE memberships ADD COLUMN warehouses TEXT NOT NULL DEFAULT '';
ALTER TABLE memberships ADD COLUMN approval_limit INTEGER;
ALTER TABLE memberships ADD COLUMN password_hash TEXT NOT NULL DEFAULT '';
CREATE UNIQUE INDEX memberships_email ON memberships(org,email) WHERE email!='';
DROP TABLE preferences;
CREATE TABLE preferences(org TEXT, actor TEXT, json TEXT NOT NULL CHECK(json_valid(json)), PRIMARY KEY(org,actor), FOREIGN KEY(org,actor) REFERENCES memberships(org,actor));`},
	{3, "projection", `
ALTER TABLE records ADD COLUMN number TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN date TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN amount INTEGER NOT NULL DEFAULT 0;
ALTER TABLE records ADD COLUMN amount_nok INTEGER NOT NULL DEFAULT 0;
ALTER TABLE records ADD COLUMN currency TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN owner TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN warehouse TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN product TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN category TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN flags TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN search TEXT NOT NULL DEFAULT '';
ALTER TABLE records ADD COLUMN created TEXT NOT NULL DEFAULT '';
CREATE INDEX records_kind_date ON records(org,kind,date,id);
CREATE INDEX records_kind_status_date ON records(org,kind,status,date,id);
CREATE INDEX records_kind_number ON records(org,kind,number);
CREATE INDEX records_kind_customer ON records(org,kind,customer,date) WHERE customer!='';
CREATE INDEX records_kind_supplier ON records(org,kind,supplier,date) WHERE supplier!='';
CREATE INDEX records_kind_owner ON records(org,kind,owner,status) WHERE owner!='';
CREATE INDEX records_kind_product ON records(org,kind,product) WHERE product!='';
CREATE INDEX records_kind_warehouse ON records(org,kind,warehouse,status) WHERE warehouse!='';
CREATE INDEX records_kind_category ON records(org,kind,category) WHERE category!='';
CREATE TABLE counters(org TEXT NOT NULL, kind TEXT NOT NULL, next INTEGER NOT NULL, PRIMARY KEY(org,kind));
CREATE TABLE order_lines(org TEXT NOT NULL, order_id TEXT NOT NULL, line TEXT NOT NULL, position INTEGER NOT NULL, product TEXT NOT NULL DEFAULT '', site TEXT NOT NULL DEFAULT '', quantity INTEGER NOT NULL DEFAULT 0, reserved INTEGER NOT NULL DEFAULT 0, delivered INTEGER NOT NULL DEFAULT 0, price INTEGER NOT NULL DEFAULT 0, discount_bp INTEGER NOT NULL DEFAULT 0, net INTEGER NOT NULL DEFAULT 0, vat_bp INTEGER NOT NULL DEFAULT 2500, cost INTEGER NOT NULL DEFAULT 0, due TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT '', PRIMARY KEY(order_id,line));
CREATE INDEX order_lines_product ON order_lines(org,product,due);
CREATE INDEX order_lines_due ON order_lines(org,due);
CREATE TABLE purchase_lines(org TEXT NOT NULL, purchase_id TEXT NOT NULL, line TEXT NOT NULL, product TEXT NOT NULL DEFAULT '', quantity INTEGER NOT NULL DEFAULT 0, received INTEGER NOT NULL DEFAULT 0, invoiced INTEGER NOT NULL DEFAULT 0, cost INTEGER NOT NULL DEFAULT 0, due TEXT NOT NULL DEFAULT '', PRIMARY KEY(purchase_id,line));
CREATE INDEX purchase_lines_product ON purchase_lines(org,product,due);
ALTER TABLE movements RENAME TO movements_old;
DROP INDEX movements_batch;
CREATE TABLE movements(id INTEGER PRIMARY KEY, org TEXT NOT NULL, batch TEXT NOT NULL, product TEXT NOT NULL DEFAULT '', warehouse TEXT NOT NULL DEFAULT '', record TEXT NOT NULL, kind TEXT NOT NULL, quantity INTEGER NOT NULL, unit_cost INTEGER NOT NULL DEFAULT 0, reason TEXT NOT NULL, actor TEXT NOT NULL DEFAULT '', at TEXT NOT NULL);
INSERT INTO movements(org,batch,product,warehouse,record,kind,quantity,unit_cost,reason,at)
SELECT m.org, m.batch, COALESCE(json_extract(b.data,'$.product'),''), COALESCE(json_extract(b.data,'$.warehouse'),''), m.record,
  CASE m.reason WHEN 'Opening balance' THEN 'opening' WHEN 'Purchase receipt' THEN 'receipt' WHEN 'Shipment dispatched' THEN 'shipment' WHEN 'Transfer dispatched' THEN 'transfer-out' WHEN 'Transfer received' THEN 'transfer-in' WHEN 'Split quality hold' THEN 'split' WHEN 'Returned goods received' THEN 'return' ELSE 'adjustment' END,
  m.quantity, COALESCE(json_extract(p.data,'$.cost'),0), m.reason, m.at
FROM movements_old m LEFT JOIN records b ON b.id=m.batch LEFT JOIN records p ON p.id=json_extract(b.data,'$.product') ORDER BY m.at, m.rowid;
DROP TABLE movements_old;
CREATE INDEX movements_batch ON movements(org,batch,id);
CREATE INDEX movements_pair ON movements(org,product,warehouse,id);
CREATE INDEX movements_at ON movements(org,at,id);
CREATE INDEX movements_kind ON movements(org,kind,id);
ALTER TABLE reservations ADD COLUMN line TEXT NOT NULL DEFAULT '';
CREATE INDEX reservations_order ON reservations(org,order_id);
CREATE TABLE stock_levels(org TEXT NOT NULL, product TEXT NOT NULL, warehouse TEXT NOT NULL, on_hand INTEGER NOT NULL DEFAULT 0, held INTEGER NOT NULL DEFAULT 0, reserved INTEGER NOT NULL DEFAULT 0, incoming INTEGER NOT NULL DEFAULT 0, value INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(org,product,warehouse));
CREATE INDEX stock_levels_warehouse ON stock_levels(org,warehouse);
CREATE TABLE reorder(org TEXT NOT NULL, product TEXT NOT NULL, warehouse TEXT NOT NULL, point INTEGER NOT NULL, quantity INTEGER NOT NULL, supplier TEXT NOT NULL DEFAULT '', PRIMARY KEY(org,product,warehouse));
CREATE TABLE categories(id TEXT PRIMARY KEY, org TEXT NOT NULL, parent TEXT NOT NULL DEFAULT '', name_en TEXT NOT NULL, name_nb TEXT NOT NULL, path TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0);
CREATE INDEX categories_parent ON categories(org,parent);
CREATE TABLE prices(org TEXT NOT NULL, list TEXT NOT NULL, product TEXT NOT NULL, price INTEGER NOT NULL, currency TEXT NOT NULL DEFAULT 'NOK', valid_from TEXT NOT NULL, PRIMARY KEY(org,list,product,valid_from));
CREATE TABLE rates(org TEXT NOT NULL, currency TEXT NOT NULL, month TEXT NOT NULL, rate_ppm INTEGER NOT NULL, PRIMARY KEY(org,currency,month));
CREATE TABLE lanes(org TEXT NOT NULL, from_warehouse TEXT NOT NULL, to_warehouse TEXT NOT NULL, transit_days INTEGER NOT NULL, PRIMARY KEY(org,from_warehouse,to_warehouse));
CREATE TABLE resources(id TEXT PRIMARY KEY, org TEXT NOT NULL, name TEXT NOT NULL, kind TEXT NOT NULL, warehouse TEXT NOT NULL DEFAULT '', hours TEXT NOT NULL DEFAULT '[]');
CREATE TABLE booking_slots(org TEXT NOT NULL, booking TEXT PRIMARY KEY, work_item TEXT NOT NULL DEFAULT '', resource TEXT NOT NULL DEFAULT '', start_ms INTEGER NOT NULL, end_ms INTEGER NOT NULL, active INTEGER NOT NULL DEFAULT 1);
CREATE INDEX booking_slots_resource ON booking_slots(org,resource,start_ms);
ALTER TABLE audit ADD COLUMN actor_name TEXT NOT NULL DEFAULT '';
ALTER TABLE audit ADD COLUMN kind TEXT NOT NULL DEFAULT '';
ALTER TABLE audit ADD COLUMN number TEXT NOT NULL DEFAULT '';
ALTER TABLE audit ADD COLUMN detail TEXT NOT NULL DEFAULT '{"changes":[]}';
CREATE INDEX audit_org ON audit(org,id);
CREATE INDEX audit_actor ON audit(org,actor,id);`},
	// Indexes no query can use (EXPLAIN QUERY PLAN, full seed, 17 MB): records_query (status, title)
	// is served by records_kind_status_date; the partial indexes on customer, supplier, owner,
	// product, warehouse and category are never chosen, because SQLite does not infer
	// `customer!=''` from `customer=?`; movements_kind has no reader. records_customer
	// (org,customer,kind) stays: it serves the portal's customer queries.
	{4, "slim indexes", `
DROP INDEX IF EXISTS records_query;
DROP INDEX IF EXISTS records_kind_customer;
DROP INDEX IF EXISTS records_kind_supplier;
DROP INDEX IF EXISTS records_kind_owner;
DROP INDEX IF EXISTS records_kind_product;
DROP INDEX IF EXISTS records_kind_warehouse;
DROP INDEX IF EXISTS records_kind_category;
DROP INDEX IF EXISTS movements_kind;`},
	// klar-go owns sessions, idempotency and the audit trail (K1). Every audit row is copied into
	// klar_audit: the organisation is tenant_id, the person user_id (membership rowid), the record
	// entity and entity_id; Harbor's own fields (org, actor, command, revision, origin, number)
	// go into detail. The old sessions end (people sign in again); the stored command outcomes
	// give way to klar_idempotency (a retry of an older command runs as new). `audit` becomes a view over
	// klar_audit with Harbor's columns, and an insert into it writes klar_audit, so the readers
	// and writers keep their SQL. Rows of the package itself (sign-in, request.write) carry no
	// origin and stay out of the view.
	{5, "klar tables", `
INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key,tenant_id)
SELECT a.at, m.rowid, a.actor_name, a.action, a.kind, a.record, a.summary,
  json_set(CASE WHEN json_valid(a.detail) THEN a.detail ELSE '{"changes":[]}' END,
    '$.org', a.org, '$.actor', a.actor, '$.command', a.command, '$.revision', a.revision, '$.origin', a.origin, '$.number', a.number),
  '', o.rowid
FROM audit a LEFT JOIN memberships m ON m.org=a.org AND m.actor=a.actor LEFT JOIN organizations o ON o.id=a.org
ORDER BY a.id;
DROP TABLE audit;
DROP TABLE sessions;
DROP TABLE commands;
CREATE INDEX klar_audit_record ON klar_audit(tenant_id, entity_id, id);
CREATE VIEW audit AS
SELECT k.id AS id, o.id AS org, json_extract(k.detail,'$.actor') AS actor, json_extract(k.detail,'$.command') AS command,
  k.action AS action, k.entity_id AS record, json_extract(k.detail,'$.revision') AS revision, k.at AS at,
  json_extract(k.detail,'$.origin') AS origin, k.summary AS summary, k.user_name AS actor_name, k.entity AS kind,
  json_extract(k.detail,'$.number') AS number, json_remove(k.detail,'$.org','$.actor','$.command','$.revision','$.origin','$.number') AS detail
FROM klar_audit k JOIN organizations o ON o.rowid=k.tenant_id
WHERE json_extract(k.detail,'$.origin') IS NOT NULL;
CREATE TRIGGER audit_insert INSTEAD OF INSERT ON audit BEGIN
  INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key,tenant_id)
  VALUES(NEW.at, (SELECT rowid FROM memberships WHERE org=NEW.org AND actor=NEW.actor), coalesce(NEW.actor_name,''),
    NEW.action, coalesce(NEW.kind,''), coalesce(NEW.record,''), NEW.summary,
    json_set(coalesce(NEW.detail,'{"changes":[]}'), '$.org', NEW.org, '$.actor', NEW.actor, '$.command', NEW.command,
      '$.revision', coalesce(NEW.revision,0), '$.origin', coalesce(NEW.origin,'human'), '$.number', coalesce(NEW.number,'')),
    '', (SELECT rowid FROM organizations WHERE id=NEW.org));
END;`},
	// The server reads and writes klar_audit itself now (audit.go): the bridge of version 5 goes.
	{6, "audit view", `
DROP TRIGGER audit_insert;
DROP VIEW audit;`},
	// The saved views of the lists: one row per person and list; actor '' is the organisation's
	// shared views (search.go).
	{7, "saved views", `
CREATE TABLE saved_views(org TEXT NOT NULL, actor TEXT NOT NULL, list TEXT NOT NULL, json TEXT NOT NULL, PRIMARY KEY(org,actor,list)) WITHOUT ROWID;`},
	// The discussions of orders and quotations (discussion.go).
	{8, "comments", `
CREATE TABLE comments(id INTEGER PRIMARY KEY, org TEXT NOT NULL, record TEXT NOT NULL, visibility TEXT NOT NULL CHECK(visibility IN ('internal','shared')),
  parent INTEGER NOT NULL DEFAULT 0, author TEXT NOT NULL, author_name TEXT NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
CREATE INDEX comments_record ON comments(org,record,id);`},
	// The new prices of a price change (pricing.go); published, they are copied into `prices`.
	{9, "price changes", `
CREATE TABLE price_change_lines(org TEXT NOT NULL, change TEXT NOT NULL, product TEXT NOT NULL, price INTEGER NOT NULL, old INTEGER NOT NULL, PRIMARY KEY(org,change,product)) WITHOUT ROWID;`},
	// The lines of a cycle count (counts.go). `seen` is the last movement known when the line was
	// counted (at first the snapshot), `unit` the cost of one unit in NOK, `over` a difference over the limit.
	{10, "count lines", `
CREATE TABLE count_lines(org TEXT NOT NULL, count TEXT NOT NULL, batch TEXT NOT NULL, product TEXT NOT NULL, bin TEXT NOT NULL, expected INTEGER NOT NULL, counted INTEGER, seen INTEGER NOT NULL, counted_by TEXT NOT NULL DEFAULT '', variance INTEGER, over INTEGER NOT NULL DEFAULT 0, unit INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(org,count,batch)) WITHOUT ROWID;
CREATE INDEX count_lines_batch ON count_lines(org,batch);`},
	// Measured at the full seed (budget_test.go): the transfers toward a pair, for every pair a
	// command touches (levels.go); the sums of the ledger, for all of it and for one batch, are read
	// from the index alone.
	{11, "speed indexes", `
CREATE INDEX records_transfers ON records(org,product,warehouse) WHERE kind='transfers';
DROP INDEX movements_pair;
CREATE INDEX movements_pair ON movements(org,product,warehouse,quantity);
DROP INDEX movements_batch;
CREATE INDEX movements_batch ON movements(org,batch,id,quantity);`},
	// 0 days came from a customer without terms, and its invoice used 30. Now 0 means due at once.
	{12, "standard terms", `
UPDATE records SET data=json_set(data,'$.paymentTerms',30) WHERE json_extract(data,'$.paymentTerms')=0
AND (kind='orders' OR kind='quotations' AND status NOT IN ('accepted','superseded'))
AND NOT EXISTS(SELECT 1 FROM records c WHERE c.id=records.customer AND json_extract(c.data,'$.paymentTerms') IS NOT NULL);`},
	// 1 MB of the full seed. No query looks for order lines by day alone: they are found by order or
	// by product. movements.id is the rowid, which ends every index entry already.
	{13, "slim indexes again", `
DROP INDEX order_lines_due;
DROP INDEX movements_at;
CREATE INDEX movements_at ON movements(org,at);`},
}

// errLearningDatabase is returned for a file of the learning build. Nothing is changed in it.
var errLearningDatabase = errors.New("this file is the database of the learning build (it has records and no meta table); Harbor does not migrate it and never resets it: start with --db data/harbor-v2.sqlite")

// checkDatabaseFile reads sqlite_master of an existing file with a plain connection (no pragmas,
// so the file is not touched) and refuses the learning database.
func checkDatabaseFile(path string) error {
	if info, e := os.Stat(path); e != nil || info.Size() == 0 {
		return nil
	}
	db, e := sql.Open("sqlite", path)
	if e != nil {
		return e
	}
	defer db.Close()
	var records, meta int
	if e = db.QueryRow(`SELECT coalesce(sum(name='records'),0), coalesce(sum(name='meta'),0) FROM sqlite_master WHERE type='table'`).Scan(&records, &meta); e != nil {
		return e
	}
	if records > 0 && meta == 0 {
		return errLearningDatabase
	}
	return nil
}

func prepareDirectory(path string) error { return os.MkdirAll(filepath.Dir(path), 0700) }
