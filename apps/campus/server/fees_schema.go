package main

// feesSQL is migration 16 (S30): fee items, invoices with their lines, payments, and the bursar. The
// CHECK of users.role is widened the way migration 13 widened students.status.
const feesSQL = `
CREATE TABLE fee_items(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, code TEXT NOT NULL, name TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('tuition','activity','deposit','materials')), year_level INTEGER,
  amount_minor INTEGER NOT NULL CHECK(amount_minor>=0), currency TEXT NOT NULL CHECK(currency IN ('NOK','EUR')),
  per TEXT NOT NULL CHECK(per IN ('term','year','once')), active INTEGER NOT NULL DEFAULT 1, UNIQUE(code, currency));
CREATE INDEX fee_items_kind ON fee_items(kind, currency);
CREATE TABLE invoices(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, number TEXT UNIQUE, kid TEXT,
  student_id INTEGER NOT NULL REFERENCES students(id), guardian_id INTEGER NOT NULL REFERENCES guardians(id),
  term_id INTEGER REFERENCES terms(id), kind TEXT NOT NULL CHECK(kind IN ('tuition','deposit','other','credit')),
  credits_invoice_id INTEGER REFERENCES invoices(id),
  status TEXT NOT NULL DEFAULT 'draft' CHECK(status IN ('draft','issued','partly_paid','paid','credited','void')),
  issued_on TEXT, due_on TEXT, currency TEXT NOT NULL CHECK(currency IN ('NOK','EUR')),
  total_minor INTEGER NOT NULL DEFAULT 0, paid_minor INTEGER NOT NULL DEFAULT 0, credited_minor INTEGER NOT NULL DEFAULT 0,
  reminder_level INTEGER NOT NULL DEFAULT 0, last_reminded_on TEXT, note TEXT NOT NULL DEFAULT '', void_reason TEXT NOT NULL DEFAULT '');
CREATE INDEX invoices_status_due ON invoices(status, due_on);
CREATE INDEX invoices_student ON invoices(student_id);
CREATE INDEX invoices_guardian ON invoices(guardian_id);
CREATE UNIQUE INDEX invoices_tuition ON invoices(student_id, term_id) WHERE kind='tuition' AND status<>'void';
CREATE TABLE invoice_lines(
  id INTEGER PRIMARY KEY, invoice_id INTEGER NOT NULL REFERENCES invoices(id), position INTEGER NOT NULL,
  fee_item_id INTEGER REFERENCES fee_items(id), description TEXT NOT NULL, quantity INTEGER NOT NULL CHECK(quantity>0),
  unit_minor INTEGER NOT NULL, amount_minor INTEGER NOT NULL);
CREATE INDEX invoice_lines_invoice ON invoice_lines(invoice_id);
CREATE TABLE payments(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, invoice_id INTEGER NOT NULL REFERENCES invoices(id),
  received_on TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor>0), currency TEXT NOT NULL,
  method TEXT NOT NULL CHECK(method IN ('bank','card','cash')), reference TEXT NOT NULL DEFAULT '',
  recorded_by INTEGER REFERENCES users(id), reversed_at TEXT, reverse_reason TEXT NOT NULL DEFAULT '');
CREATE INDEX payments_received ON payments(received_on, id);
CREATE INDEX payments_invoice ON payments(invoice_id);
PRAGMA writable_schema=ON;
UPDATE sqlite_schema SET sql=replace(sql, '''administrator'',''registrar'',''teacher'',''guardian''', '''administrator'',''registrar'',''teacher'',''guardian'',''bursar''')
  WHERE type='table' AND name='users';
PRAGMA writable_schema=RESET;
`
