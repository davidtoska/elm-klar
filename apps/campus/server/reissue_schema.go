package main

// reissueSQL is migration 15 (S34). A student has one current report card per term, not one card: a
// corrected card replaces the old one, which stays with superseded_by set. SQLite cannot drop a table's
// UNIQUE, so both tables are rebuilt (the lines too: dropping the cards would cascade to them).
// excuse_batches is one press of "Mark excused"; the marks keep what they were before it.
const reissueSQL = `
CREATE TABLE report_cards_new(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  student_id INTEGER NOT NULL REFERENCES students(id), term_id INTEGER NOT NULL REFERENCES terms(id),
  status TEXT NOT NULL CHECK(status IN ('draft','published')), issued_on TEXT NOT NULL, signatory TEXT NOT NULL,
  published_at TEXT, homeroom_comment TEXT NOT NULL DEFAULT '', lessons_total INTEGER NOT NULL DEFAULT 0,
  absent_days INTEGER NOT NULL DEFAULT 0, absent_lessons INTEGER NOT NULL DEFAULT 0,
  excused_lessons INTEGER NOT NULL DEFAULT 0, late_lessons INTEGER NOT NULL DEFAULT 0,
  superseded_by INTEGER REFERENCES report_cards_new(id), corrected_on TEXT, reissue_reason TEXT NOT NULL DEFAULT '');
INSERT INTO report_cards_new(id,version,student_id,term_id,status,issued_on,signatory,published_at,homeroom_comment,
  lessons_total,absent_days,absent_lessons,excused_lessons,late_lessons)
  SELECT id,version,student_id,term_id,status,issued_on,signatory,published_at,homeroom_comment,
  lessons_total,absent_days,absent_lessons,excused_lessons,late_lessons FROM report_cards;
CREATE TABLE report_card_lines_new(
  id INTEGER PRIMARY KEY, report_card_id INTEGER NOT NULL REFERENCES report_cards_new(id) ON DELETE CASCADE,
  course_code TEXT NOT NULL, course_title TEXT NOT NULL, teacher_name TEXT NOT NULL DEFAULT '',
  percent_bp INTEGER, mark TEXT NOT NULL DEFAULT '', credits INTEGER NOT NULL DEFAULT 1,
  comment TEXT NOT NULL DEFAULT '', position INTEGER NOT NULL DEFAULT 0);
INSERT INTO report_card_lines_new SELECT id,report_card_id,course_code,course_title,teacher_name,percent_bp,mark,credits,comment,position FROM report_card_lines;
DROP TABLE report_card_lines;
DROP TABLE report_cards;
ALTER TABLE report_cards_new RENAME TO report_cards;
ALTER TABLE report_card_lines_new RENAME TO report_card_lines;
CREATE UNIQUE INDEX report_cards_current ON report_cards(student_id, term_id) WHERE superseded_by IS NULL;
CREATE INDEX report_cards_term ON report_cards(term_id, status);
CREATE INDEX report_cards_superseded ON report_cards(superseded_by) WHERE superseded_by IS NOT NULL;
CREATE INDEX report_card_lines_card ON report_card_lines(report_card_id, position);
CREATE TABLE excuse_batches(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, actor_id INTEGER REFERENCES users(id), reason TEXT NOT NULL,
  count INTEGER NOT NULL DEFAULT 0, reverted_at TEXT);
ALTER TABLE attendance_marks ADD COLUMN status_before TEXT;
ALTER TABLE attendance_marks ADD COLUMN minutes_before INTEGER;
ALTER TABLE attendance_marks ADD COLUMN note_before TEXT;
CREATE INDEX attendance_marks_batch ON attendance_marks(batch_id) WHERE batch_id IS NOT NULL;
`
