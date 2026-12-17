package main

// followupsSQL is migration 11 (S26): absence follow-ups and student notes.
// A follow-up is opened once per student, section and reason while it is not resolved; the unique
// index uses 0 for "no section" because NULLs never collide in SQLite.
const followupsSQL = `
CREATE TABLE followups(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  student_id INTEGER NOT NULL REFERENCES students(id), section_id INTEGER REFERENCES sections(id),
  opened_on TEXT NOT NULL, resolved_on TEXT,
  reason TEXT NOT NULL CHECK(reason IN ('chronic','unexplained','limitWarning','limitExceeded')),
  status TEXT NOT NULL DEFAULT 'open' CHECK(status IN ('open','contacted','resolved')),
  note TEXT NOT NULL DEFAULT '', assigned_to INTEGER REFERENCES staff(id));
CREATE UNIQUE INDEX followups_open ON followups(student_id, COALESCE(section_id,0), reason) WHERE status<>'resolved';
CREATE INDEX followups_status ON followups(status, opened_on);
CREATE INDEX followups_assigned ON followups(assigned_to);
CREATE TABLE student_notes(
  id INTEGER PRIMARY KEY, student_id INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
  at TEXT NOT NULL, author_id INTEGER REFERENCES users(id),
  category TEXT NOT NULL CHECK(category IN ('academic','pastoral','behaviour','contact')),
  body TEXT NOT NULL, restricted INTEGER NOT NULL DEFAULT 0);
CREATE INDEX student_notes_student ON student_notes(student_id, at);
`
