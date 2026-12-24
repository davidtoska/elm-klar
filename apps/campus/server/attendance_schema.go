package main

// attendanceIndexes are the three secondary indexes of attendance_marks (3.1). The migration
// creates them for an empty database; the seed drops and recreates them around its bulk insert.
const attendanceIndexes = `
CREATE INDEX IF NOT EXISTS attendance_marks_date ON attendance_marks(date, id);
CREATE INDEX IF NOT EXISTS attendance_marks_student ON attendance_marks(student_id, date);
CREATE INDEX IF NOT EXISTS attendance_marks_exceptions ON attendance_marks(date, student_id) WHERE status <> 'present';
`

// attendanceSQL is migration 6. absence_notices is created here because a register reads it
// (a covered student starts as excused); the notice routes and screens arrive with S13.
const attendanceSQL = `
CREATE TABLE attendance_marks(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  lesson_id INTEGER NOT NULL REFERENCES lessons(id), student_id INTEGER NOT NULL REFERENCES students(id),
  date TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('present','absent','late','excused','activity')),
  minutes_late INTEGER CHECK(minutes_late IS NULL OR minutes_late BETWEEN 0 AND 45),
  note TEXT NOT NULL DEFAULT '', excused_by_notice_id INTEGER, batch_id INTEGER,
  UNIQUE(lesson_id, student_id));
CREATE TABLE student_days(
  student_id INTEGER NOT NULL REFERENCES students(id), date TEXT NOT NULL,
  marks INTEGER NOT NULL DEFAULT 0, absent INTEGER NOT NULL DEFAULT 0,
  late INTEGER NOT NULL DEFAULT 0, excused INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(student_id, date));
CREATE INDEX student_days_date ON student_days(date);
CREATE TABLE absence_notices(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  student_id INTEGER NOT NULL REFERENCES students(id), from_date TEXT NOT NULL, to_date TEXT NOT NULL,
  reason TEXT NOT NULL CHECK(reason IN ('illness','appointment','family','other')),
  text TEXT NOT NULL DEFAULT '', source TEXT NOT NULL DEFAULT 'office' CHECK(source IN ('office','guardian')),
  reported_by TEXT NOT NULL DEFAULT '', guardian_id INTEGER REFERENCES guardians(id),
  recorded_by INTEGER REFERENCES users(id), recorded_at TEXT NOT NULL);
CREATE INDEX absence_notices_student ON absence_notices(student_id, from_date);
CREATE INDEX absence_notices_from ON absence_notices(from_date);
` + attendanceIndexes

// attendanceSpeedSQL (migration 17) makes indexes cover what the log, the reports, the charts and the invoices read. The
// exceptions have the id second, so the log's order by date and id needs no sort.
const attendanceSpeedSQL = `
DROP INDEX IF EXISTS attendance_marks_exceptions;
DROP INDEX IF EXISTS student_days_date;
CREATE INDEX student_days_date ON student_days(date, student_id, marks, absent, late, excused);
CREATE INDEX invoices_by_number ON invoices(COALESCE(number, ''));
` + attendanceExceptions

const attendanceExceptions = `
CREATE INDEX IF NOT EXISTS attendance_marks_exceptions ON attendance_marks(date, id, status, student_id) WHERE status <> 'present';
`
