package main

// bankSQL is migration 12 (plan S14): the bank accounts, the staged statement imports and the
// columns a bank line needs to be found, matched and told apart from a repeated import. The
// three accounts are reference data (INSERT OR IGNORE, so a database that has them is left
// alone); the backfill gives every earlier line the operating account, a fingerprint of its
// own and the status `matched` where a payment is linked.
//
// bank_account_id has no REFERENCES: SQLite refuses a column with one and a default that is
// not NULL when it is added to a table that exists. The bank_accounts row 1 is the operating
// account, so the default is always a real account.
const bankSQL = `
CREATE TABLE bank_accounts(
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, name_nb TEXT NOT NULL DEFAULT '',
  account_id INTEGER NOT NULL UNIQUE REFERENCES accounts(id),
  bank_account_no TEXT NOT NULL DEFAULT '', iban TEXT NOT NULL DEFAULT '',
  currency TEXT NOT NULL DEFAULT 'NOK', opening_balance INTEGER NOT NULL DEFAULT 0,
  opening_date TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1);
INSERT OR IGNORE INTO bank_accounts(id,name,name_nb,account_id,bank_account_no,iban,opening_date)
  VALUES(1,'Operating account','Driftskonto',(SELECT id FROM accounts WHERE code='1920'),'12345678903','NO7112345678903','2024-01-01');
INSERT OR IGNORE INTO bank_accounts(id,name,name_nb,account_id,bank_account_no,iban,opening_date)
  VALUES(2,'Savings account','Sparekonto',(SELECT id FROM accounts WHERE code='1930'),'42001122333','NO6642001122333','2024-01-01');
INSERT OR IGNORE INTO bank_accounts(id,name,name_nb,account_id,bank_account_no,iban,opening_date)
  VALUES(3,'Tax withholding account','Skattetrekkskonto',(SELECT id FROM accounts WHERE code='1950'),'60123456702','NO6460123456702','2024-01-01');

CREATE TABLE bank_imports(
  id INTEGER PRIMARY KEY, bank_account_id INTEGER NOT NULL REFERENCES bank_accounts(id),
  filename TEXT NOT NULL, encoding TEXT NOT NULL DEFAULT 'utf8',
  uploaded_by INTEGER NOT NULL REFERENCES users(id), uploaded_at TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'staged' CHECK(status IN ('staged','committed','discarded')),
  mapping_json TEXT NOT NULL DEFAULT '{}', content BLOB NOT NULL DEFAULT x'',
  row_count INTEGER NOT NULL DEFAULT 0, new_count INTEGER NOT NULL DEFAULT 0,
  duplicate_count INTEGER NOT NULL DEFAULT 0, error_count INTEGER NOT NULL DEFAULT 0,
  exact_count INTEGER NOT NULL DEFAULT 0, from_date TEXT NOT NULL DEFAULT '', to_date TEXT NOT NULL DEFAULT '',
  committed_at TEXT);
CREATE INDEX bank_imports_account ON bank_imports(bank_account_id, uploaded_at);
CREATE TABLE bank_import_rows(
  id INTEGER PRIMARY KEY, import_id INTEGER NOT NULL REFERENCES bank_imports(id) ON DELETE CASCADE,
  row_no INTEGER NOT NULL, raw TEXT NOT NULL DEFAULT '[]', txn_date TEXT NOT NULL DEFAULT '',
  amount INTEGER NOT NULL DEFAULT 0, text TEXT NOT NULL DEFAULT '', reference TEXT NOT NULL DEFAULT '',
  kid TEXT NOT NULL DEFAULT '', counterparty TEXT NOT NULL DEFAULT '', problem TEXT NOT NULL DEFAULT '',
  duplicate INTEGER NOT NULL DEFAULT 0, fingerprint TEXT NOT NULL DEFAULT '');
CREATE INDEX bank_import_rows_import ON bank_import_rows(import_id, row_no);

ALTER TABLE bank_transactions ADD COLUMN bank_account_id INTEGER NOT NULL DEFAULT 1;
ALTER TABLE bank_transactions ADD COLUMN import_id INTEGER;
ALTER TABLE bank_transactions ADD COLUMN kid TEXT NOT NULL DEFAULT '';
ALTER TABLE bank_transactions ADD COLUMN counterparty TEXT NOT NULL DEFAULT '';
ALTER TABLE bank_transactions ADD COLUMN counterparty_account TEXT NOT NULL DEFAULT '';
ALTER TABLE bank_transactions ADD COLUMN fingerprint TEXT NOT NULL DEFAULT '';
ALTER TABLE bank_transactions ADD COLUMN status TEXT NOT NULL DEFAULT 'open' CHECK(status IN ('open','matched','ignored'));
ALTER TABLE bank_transactions ADD COLUMN matched_at TEXT;
ALTER TABLE bank_transactions ADD COLUMN matched_by INTEGER;
ALTER TABLE bank_transactions ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
` + bankLegacySQL + `
CREATE UNIQUE INDEX bank_txn_fingerprint ON bank_transactions(bank_account_id, fingerprint) WHERE fingerprint<>'';
CREATE INDEX bank_txn_status ON bank_transactions(bank_account_id, status, txn_date, id);
CREATE INDEX bank_txn_kid ON bank_transactions(kid) WHERE kid<>'';
CREATE INDEX bank_txn_amount ON bank_transactions(amount);
`

// bankLegacySQL gives lines that have no fingerprint yet one of their own and the status their
// payment says. The migration and the seed run the same text, so a fresh and a migrated
// database agree; a line that already has a fingerprint (an import) is not touched.
const bankLegacySQL = `
UPDATE bank_transactions SET fingerprint='legacy-'||id WHERE fingerprint='';
UPDATE bank_transactions SET status='matched' WHERE payment_id IS NOT NULL AND status='open';
`
