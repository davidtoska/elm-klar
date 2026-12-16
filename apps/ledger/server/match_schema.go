package main

// matchSQL is migration 13 (plan S15): the links between a bank line and what settles it, and
// the column that says a payment was undone. A line is `matched` exactly when its links sum to
// its amount (invariant 8). Every earlier line that has a payment gets one link of kind
// `payment`, so the bank identity reads the links and never `payments.bank_txn_id`.
const matchSQL = `
CREATE TABLE bank_matches(
  id INTEGER PRIMARY KEY, bank_txn_id INTEGER NOT NULL REFERENCES bank_transactions(id),
  batch_id INTEGER, kind TEXT NOT NULL CHECK(kind IN ('payment','existing','entry','transfer')),
  payment_id INTEGER REFERENCES payments(id), entry_id INTEGER REFERENCES journal_entries(id),
  amount INTEGER NOT NULL, created_by INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL);
CREATE INDEX bank_matches_txn ON bank_matches(bank_txn_id);
CREATE INDEX bank_matches_batch ON bank_matches(batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX bank_matches_entry ON bank_matches(entry_id) WHERE entry_id IS NOT NULL;
ALTER TABLE payments ADD COLUMN reversed_entry_id INTEGER REFERENCES journal_entries(id);
` + bankMatchBackfillSQL

// bankMatchBackfillSQL links every line that has a payment and no link yet. The migration and
// the seed run the same text.
const bankMatchBackfillSQL = `
INSERT INTO bank_matches(bank_txn_id,kind,payment_id,entry_id,amount,created_by,created_at)
SELECT b.id,'payment',p.id,p.entry_id,p.amount,p.created_by,p.created_at
FROM payments p JOIN bank_transactions b ON b.id=p.bank_txn_id
WHERE p.reversed_entry_id IS NULL AND NOT EXISTS (SELECT 1 FROM bank_matches m WHERE m.bank_txn_id=b.id);
`
