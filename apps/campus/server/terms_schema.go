package main

// reportCardSQL is migration 8 (S18): the report cards that closing a term writes. Lines are copies of
// the enrolments, not joins, so a later name change does not alter a card (3.2).
const reportCardSQL = `
CREATE TABLE report_cards(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  student_id INTEGER NOT NULL REFERENCES students(id), term_id INTEGER NOT NULL REFERENCES terms(id),
  status TEXT NOT NULL CHECK(status IN ('draft','published')), issued_on TEXT NOT NULL, signatory TEXT NOT NULL,
  published_at TEXT, homeroom_comment TEXT NOT NULL DEFAULT '', lessons_total INTEGER NOT NULL DEFAULT 0,
  absent_days INTEGER NOT NULL DEFAULT 0, absent_lessons INTEGER NOT NULL DEFAULT 0,
  excused_lessons INTEGER NOT NULL DEFAULT 0, late_lessons INTEGER NOT NULL DEFAULT 0,
  UNIQUE(student_id, term_id));
CREATE INDEX report_cards_term ON report_cards(term_id, status);
CREATE TABLE report_card_lines(
  id INTEGER PRIMARY KEY, report_card_id INTEGER NOT NULL REFERENCES report_cards(id) ON DELETE CASCADE,
  course_code TEXT NOT NULL, course_title TEXT NOT NULL, teacher_name TEXT NOT NULL DEFAULT '',
  percent_bp INTEGER, mark TEXT NOT NULL DEFAULT '', credits INTEGER NOT NULL DEFAULT 1,
  comment TEXT NOT NULL DEFAULT '', position INTEGER NOT NULL DEFAULT 0);
CREATE INDEX report_card_lines_card ON report_card_lines(report_card_id, position);
`
