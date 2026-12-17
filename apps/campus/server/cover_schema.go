package main

// coverSQL is migration 12 (S27): the days a teacher is away. The lessons that need cover are not
// stored; they are the lessons of an absent teacher, read for one date (cover.go).
const coverSQL = `
CREATE TABLE staff_absences(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  staff_id INTEGER NOT NULL REFERENCES staff(id), from_date TEXT NOT NULL, to_date TEXT NOT NULL,
  reason TEXT NOT NULL CHECK(reason IN ('illness','course','leave','other')), note TEXT NOT NULL DEFAULT '',
  recorded_by INTEGER REFERENCES users(id), recorded_at TEXT NOT NULL,
  CHECK(from_date <= to_date));
CREATE INDEX staff_absences_from ON staff_absences(from_date);
CREATE INDEX staff_absences_staff ON staff_absences(staff_id, from_date);
`
