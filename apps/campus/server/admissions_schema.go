package main

// admissionsSQL is migration 13 (S28, S29): places per intake year and level, the applications, what
// happened to them and the documents they need. It also lets a student be 'admitted': SQLite cannot
// change a CHECK in place, and dropping the table to rebuild it would delete every row that points at
// a student, so the text of the check is changed in the schema (the way sqlite.org/lang_altertable.html
// describes for a CHECK) and the schema is read again with writable_schema=RESET.
const admissionsSQL = `
CREATE TABLE intakes(
  academic_year_id INTEGER NOT NULL REFERENCES academic_years(id), year_level INTEGER NOT NULL CHECK(year_level BETWEEN 8 AND 13),
  version INTEGER NOT NULL DEFAULT 1, places INTEGER NOT NULL CHECK(places BETWEEN 0 AND 400),
  PRIMARY KEY(academic_year_id, year_level));
CREATE TABLE applications(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, number TEXT NOT NULL UNIQUE,
  intake_year_id INTEGER NOT NULL REFERENCES academic_years(id), year_level INTEGER NOT NULL CHECK(year_level BETWEEN 8 AND 13),
  first_name TEXT NOT NULL, last_name TEXT NOT NULL, date_of_birth TEXT, current_school TEXT NOT NULL DEFAULT '',
  stage TEXT NOT NULL CHECK(stage IN ('inquiry','applied','reviewing','interview','waitlisted','offered','accepted','enrolled','declined','withdrawn')),
  position INTEGER NOT NULL, stage_since TEXT NOT NULL,
  guardian_name TEXT NOT NULL DEFAULT '', guardian_email TEXT NOT NULL DEFAULT '', guardian_phone TEXT NOT NULL DEFAULT '',
  interview_at TEXT, score INTEGER CHECK(score BETWEEN 0 AND 100), offer_expires_on TEXT, decision_note TEXT NOT NULL DEFAULT '',
  source TEXT NOT NULL CHECK(source IN ('web','referral','fair','sibling')),
  sibling_of INTEGER REFERENCES students(id), student_id INTEGER REFERENCES students(id));
CREATE INDEX applications_board ON applications(intake_year_id, year_level, stage, position);
CREATE INDEX applications_name ON applications(last_name, id);
CREATE INDEX applications_offer ON applications(stage, offer_expires_on);
CREATE TABLE application_events(
  id INTEGER PRIMARY KEY, application_id INTEGER NOT NULL REFERENCES applications(id), at TEXT NOT NULL,
  actor_id INTEGER REFERENCES users(id), from_stage TEXT NOT NULL DEFAULT '', to_stage TEXT NOT NULL, note TEXT NOT NULL DEFAULT '');
CREATE INDEX application_events_application ON application_events(application_id, at);
CREATE TABLE application_documents(
  application_id INTEGER NOT NULL REFERENCES applications(id),
  kind TEXT NOT NULL CHECK(kind IN ('form','birthCertificate','schoolReport','reference','photo')),
  received_on TEXT, PRIMARY KEY(application_id, kind));
PRAGMA writable_schema=ON;
UPDATE sqlite_schema SET sql=replace(sql, '''active'',''leave'',''graduated'',''withdrawn''', '''active'',''leave'',''graduated'',''withdrawn'',''admitted''')
  WHERE type='table' AND name='students';
PRAGMA writable_schema=RESET;
`
