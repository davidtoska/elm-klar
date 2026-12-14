package main

// migrations are applied in order and recorded in schema_migrations. Never edit an applied one;
// append a new migration instead.
var migrations = []string{
	// 1: identity
	`CREATE TABLE users(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL CHECK(role IN('guardian','teacher','admin')), team TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '', salt TEXT NOT NULL DEFAULT '', password_hash TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1);
CREATE TABLE sessions(token_hash TEXT PRIMARY KEY, user INTEGER NOT NULL REFERENCES users(id), created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE TABLE preferences(user INTEGER PRIMARY KEY REFERENCES users(id), locale TEXT NOT NULL DEFAULT 'en', theme TEXT NOT NULL DEFAULT 'light', density TEXT NOT NULL DEFAULT 'comfortable');`,
	// 2: school structure
	`CREATE TABLE terms(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, starts_on TEXT NOT NULL, ends_on TEXT NOT NULL);
CREATE TABLE subjects(id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL);
CREATE TABLE rooms(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, kind TEXT NOT NULL DEFAULT 'classroom', capacity INTEGER NOT NULL DEFAULT 30);
CREATE TABLE classes(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, year_level INTEGER NOT NULL CHECK(year_level BETWEEN 1 AND 13), homeroom INTEGER REFERENCES users(id));
CREATE TABLE courses(id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL, subject INTEGER NOT NULL REFERENCES subjects(id), class INTEGER NOT NULL REFERENCES classes(id), teacher INTEGER NOT NULL REFERENCES users(id), term INTEGER NOT NULL REFERENCES terms(id), capacity INTEGER NOT NULL DEFAULT 30, active INTEGER NOT NULL DEFAULT 1, version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX courses_class ON courses(class);
CREATE INDEX courses_teacher ON courses(teacher);
CREATE TABLE timetable_slots(id INTEGER PRIMARY KEY, course INTEGER NOT NULL REFERENCES courses(id) ON DELETE CASCADE, room INTEGER NOT NULL REFERENCES rooms(id), weekday INTEGER NOT NULL CHECK(weekday BETWEEN 1 AND 5), start_min INTEGER NOT NULL, end_min INTEGER NOT NULL, CHECK(start_min < end_min));
CREATE INDEX slots_room ON timetable_slots(room,weekday,start_min);
CREATE INDEX slots_course ON timetable_slots(course);`,
	// 3: students, guardians, enrolment
	`CREATE TABLE students(id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, name TEXT NOT NULL, class INTEGER NOT NULL REFERENCES classes(id), born_on TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'active' CHECK(status IN('active','withdrawn','graduated')), notes TEXT NOT NULL DEFAULT '', version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX students_class ON students(class);
CREATE INDEX students_name ON students(name);
CREATE TABLE guardian_links(user INTEGER NOT NULL REFERENCES users(id), student INTEGER NOT NULL REFERENCES students(id), relation TEXT NOT NULL DEFAULT 'parent', PRIMARY KEY(user,student)) WITHOUT ROWID;
CREATE INDEX guardian_links_student ON guardian_links(student);
CREATE TABLE enrolments(id INTEGER PRIMARY KEY, student INTEGER NOT NULL REFERENCES students(id), course INTEGER NOT NULL REFERENCES courses(id), status TEXT NOT NULL DEFAULT 'enrolled' CHECK(status IN('enrolled','waitlist','withdrawn')), enrolled_at TEXT NOT NULL, UNIQUE(student,course));
CREATE INDEX enrolments_course ON enrolments(course,status);`,
	// 4: gradebook, attendance, report cards
	`CREATE TABLE assessments(id INTEGER PRIMARY KEY, course INTEGER NOT NULL REFERENCES courses(id), title TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'test' CHECK(kind IN('test','homework','project','exam')), weight INTEGER NOT NULL DEFAULT 1, max_score INTEGER NOT NULL DEFAULT 100, held_on TEXT NOT NULL);
CREATE INDEX assessments_course ON assessments(course,held_on);
CREATE TABLE grades(id INTEGER PRIMARY KEY, assessment INTEGER NOT NULL REFERENCES assessments(id) ON DELETE CASCADE, student INTEGER NOT NULL REFERENCES students(id), score REAL, note TEXT NOT NULL DEFAULT '', graded_by INTEGER REFERENCES users(id), updated_at TEXT NOT NULL, UNIQUE(assessment,student));
CREATE INDEX grades_student ON grades(student);
CREATE TABLE attendance(id INTEGER PRIMARY KEY, student INTEGER NOT NULL REFERENCES students(id), day TEXT NOT NULL, status TEXT NOT NULL CHECK(status IN('present','absent','late','excused')), note TEXT NOT NULL DEFAULT '', marked_by INTEGER REFERENCES users(id), UNIQUE(student,day));
CREATE INDEX attendance_day ON attendance(day,status);
CREATE TABLE report_cards(id INTEGER PRIMARY KEY, student INTEGER NOT NULL REFERENCES students(id), term INTEGER NOT NULL REFERENCES terms(id), status TEXT NOT NULL DEFAULT 'draft' CHECK(status IN('draft','published')), comment TEXT NOT NULL DEFAULT '', conduct TEXT NOT NULL DEFAULT 'good', version INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL, UNIQUE(student,term));`,
	// 5: audit, idempotency
	`CREATE TABLE audit(id INTEGER PRIMARY KEY, at TEXT NOT NULL, user INTEGER, method TEXT NOT NULL, path TEXT NOT NULL, action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL, idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_entity ON audit(entity,entity_id);
CREATE TABLE idempotency(user INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL, request_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(user,key));`,
}
