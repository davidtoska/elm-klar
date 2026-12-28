package main

import klar "github.com/davidtoska/elm-klar/klar-go"

// The list only grows at the end. A committed migration is never edited.
var migrations = []klar.Migration{
	{Version: 1, Name: "people_and_access", SQL: `
CREATE TABLE users(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  email TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
  role TEXT NOT NULL CHECK(role IN ('administrator','registrar','teacher','guardian')),
  password_hash TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1,
  staff_id INTEGER REFERENCES staff(id), guardian_id INTEGER REFERENCES guardians(id));
CREATE TABLE sessions(
  token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
CREATE INDEX sessions_user ON sessions(user_id);
CREATE TABLE preferences(user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE, json TEXT NOT NULL);
CREATE TABLE idempotency(
  user_id INTEGER NOT NULL, key TEXT NOT NULL, method TEXT NOT NULL, path TEXT NOT NULL,
  body_hash TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL,
  PRIMARY KEY(user_id, key));
CREATE INDEX idempotency_at ON idempotency(at);
CREATE TABLE audit_log(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL DEFAULT '',
  action TEXT NOT NULL, entity TEXT NOT NULL DEFAULT '', entity_id INTEGER NOT NULL DEFAULT 0,
  summary TEXT NOT NULL DEFAULT '', detail TEXT NOT NULL DEFAULT '{}', idempotency_key TEXT NOT NULL DEFAULT '');
CREATE INDEX audit_at ON audit_log(at, id);
CREATE INDEX audit_entity ON audit_log(entity, entity_id);
CREATE INDEX audit_user ON audit_log(user_id);
CREATE TABLE counters(name TEXT PRIMARY KEY, value INTEGER NOT NULL);
CREATE TABLE departments(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE);
CREATE TABLE staff(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, number TEXT NOT NULL UNIQUE,
  first_name TEXT NOT NULL, last_name TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('teacher','office')),
  department_id INTEGER REFERENCES departments(id), email TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '',
  active INTEGER NOT NULL DEFAULT 1, max_weekly_lessons INTEGER NOT NULL DEFAULT 24);
CREATE INDEX staff_name ON staff(last_name, first_name, id);
CREATE INDEX staff_department ON staff(department_id);
CREATE TABLE rooms(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, code TEXT NOT NULL UNIQUE,
  building TEXT NOT NULL, floor INTEGER NOT NULL, capacity INTEGER NOT NULL,
  type TEXT NOT NULL CHECK(type IN ('classroom','lab','gym','music','art','hall')), active INTEGER NOT NULL DEFAULT 1);
CREATE INDEX rooms_building ON rooms(building, code);
CREATE TABLE groups(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, name TEXT NOT NULL UNIQUE, year_level INTEGER NOT NULL,
  homeroom_teacher_id INTEGER REFERENCES staff(id), room_id INTEGER REFERENCES rooms(id));
CREATE INDEX groups_year ON groups(year_level, name);
CREATE TABLE students(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, number TEXT NOT NULL UNIQUE,
  first_name TEXT NOT NULL, last_name TEXT NOT NULL, sort_name TEXT NOT NULL, date_of_birth TEXT NOT NULL,
  year_level INTEGER NOT NULL CHECK(year_level BETWEEN 8 AND 13), group_id INTEGER REFERENCES groups(id),
  status TEXT NOT NULL CHECK(status IN ('active','leave','graduated','withdrawn')),
  enrolled_on TEXT NOT NULL, left_on TEXT, email TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '',
  address TEXT NOT NULL DEFAULT '', postal_code TEXT NOT NULL DEFAULT '', city TEXT NOT NULL DEFAULT '',
  notes TEXT NOT NULL DEFAULT '', medical_note TEXT NOT NULL DEFAULT '', billing_currency TEXT NOT NULL DEFAULT 'NOK');
CREATE INDEX students_sort ON students(sort_name, id);
CREATE INDEX students_year_group ON students(year_level, group_id);
CREATE INDEX students_status ON students(status);
CREATE INDEX students_group ON students(group_id);
CREATE TABLE guardians(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, first_name TEXT NOT NULL, last_name TEXT NOT NULL,
  sort_name TEXT NOT NULL, email TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '',
  address TEXT NOT NULL DEFAULT '', postal_code TEXT NOT NULL DEFAULT '', city TEXT NOT NULL DEFAULT '',
  language TEXT NOT NULL DEFAULT 'en' CHECK(language IN ('en','nb')));
CREATE INDEX guardians_sort ON guardians(sort_name, id);
CREATE INDEX guardians_email ON guardians(email);
CREATE TABLE student_guardians(
  student_id INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
  guardian_id INTEGER NOT NULL REFERENCES guardians(id) ON DELETE CASCADE,
  relation TEXT NOT NULL CHECK(relation IN ('mother','father','guardian','other')),
  is_primary INTEGER NOT NULL DEFAULT 0, is_billing INTEGER NOT NULL DEFAULT 0,
  receives_messages INTEGER NOT NULL DEFAULT 1, portal_access INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(student_id, guardian_id));
CREATE INDEX student_guardians_guardian ON student_guardians(guardian_id);
CREATE TABLE school_settings(
  id INTEGER PRIMARY KEY CHECK(id = 1), version INTEGER NOT NULL DEFAULT 1, name TEXT NOT NULL,
  zone TEXT NOT NULL DEFAULT 'Europe/Oslo', grade_scale_id INTEGER, portal_shows_running_average INTEGER NOT NULL DEFAULT 0,
  register_lock_days INTEGER NOT NULL DEFAULT 7, absence_limit_bp INTEGER NOT NULL DEFAULT 1000,
  absence_warn_bp INTEGER NOT NULL DEFAULT 700, absence_limit_from_year INTEGER NOT NULL DEFAULT 11);
CREATE TABLE saved_views(
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, list TEXT NOT NULL, json TEXT NOT NULL,
  PRIMARY KEY(user_id, list));
`},
	{Version: 2, Name: "academic_structure", SQL: `
CREATE TABLE academic_years(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, starts_on TEXT NOT NULL, ends_on TEXT NOT NULL);
CREATE INDEX academic_years_start ON academic_years(starts_on);
CREATE TABLE terms(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, academic_year_id INTEGER NOT NULL REFERENCES academic_years(id),
  name TEXT NOT NULL UNIQUE, starts_on TEXT NOT NULL, ends_on TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('planned','open','grading','closed')));
CREATE INDEX terms_start ON terms(starts_on);
CREATE TABLE periods(id INTEGER PRIMARY KEY, number INTEGER NOT NULL UNIQUE, starts_min INTEGER NOT NULL, ends_min INTEGER NOT NULL);
CREATE TABLE courses(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, code TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
  department_id INTEGER NOT NULL REFERENCES departments(id), year_level INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('core','elective')), credits INTEGER NOT NULL DEFAULT 1,
  weekly_lessons INTEGER NOT NULL DEFAULT 4, double_lesson INTEGER NOT NULL DEFAULT 0, requires_room_type TEXT,
  description TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1);
CREATE INDEX courses_department ON courses(department_id);
CREATE INDEX courses_year ON courses(year_level, code);
CREATE TABLE course_prerequisites(
  course_id INTEGER NOT NULL REFERENCES courses(id) ON DELETE CASCADE,
  requires_course_id INTEGER NOT NULL REFERENCES courses(id), min_mark INTEGER NOT NULL DEFAULT 2,
  allow_concurrent INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(course_id, requires_course_id));
CREATE INDEX course_prerequisites_requires ON course_prerequisites(requires_course_id);
CREATE TABLE sections(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, course_id INTEGER NOT NULL REFERENCES courses(id),
  term_id INTEGER NOT NULL REFERENCES terms(id), name TEXT NOT NULL, block TEXT NOT NULL CHECK(block IN ('A','B','C','D','E','F','G')),
  group_id INTEGER REFERENCES groups(id), capacity INTEGER NOT NULL, room_id INTEGER REFERENCES rooms(id),
  status TEXT NOT NULL CHECK(status IN ('planned','open','closed','cancelled')),
  grade_status TEXT NOT NULL DEFAULT 'open' CHECK(grade_status IN ('open','submitted','returned','approved')),
  grade_note TEXT NOT NULL DEFAULT '', enrolled_count INTEGER NOT NULL DEFAULT 0, waitlist_count INTEGER NOT NULL DEFAULT 0);
CREATE INDEX sections_term_course ON sections(term_id, course_id);
CREATE INDEX sections_term_block ON sections(term_id, block);
CREATE INDEX sections_term_grade ON sections(term_id, grade_status);
CREATE INDEX sections_group ON sections(group_id);
CREATE TABLE section_teachers(
  section_id INTEGER NOT NULL REFERENCES sections(id) ON DELETE CASCADE,
  staff_id INTEGER NOT NULL REFERENCES staff(id), role TEXT NOT NULL CHECK(role IN ('primary','assistant')),
  PRIMARY KEY(section_id, staff_id));
CREATE INDEX section_teachers_staff ON section_teachers(staff_id);
`},
	{Version: 3, Name: "enrolment", SQL: `
CREATE TABLE enrollments(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  section_id INTEGER NOT NULL REFERENCES sections(id), student_id INTEGER NOT NULL REFERENCES students(id),
  status TEXT NOT NULL CHECK(status IN ('enrolled','waitlisted','dropped','completed')),
  waitlist_position INTEGER, enrolled_at TEXT NOT NULL, dropped_at TEXT, override_reason TEXT,
  final_percent_bp INTEGER, final_mark TEXT CHECK(final_mark IS NULL OR final_mark IN ('1','2','3','4','5','6','IV')),
  final_override_reason TEXT, final_comment TEXT NOT NULL DEFAULT '',
  UNIQUE(section_id, student_id));
CREATE INDEX enrollments_student ON enrollments(student_id, status);
CREATE INDEX enrollments_section ON enrollments(section_id, status, waitlist_position);
CREATE TABLE enrollment_events(
  id INTEGER PRIMARY KEY, enrollment_id INTEGER NOT NULL REFERENCES enrollments(id) ON DELETE CASCADE, at TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('enrolled','waitlisted','promoted','skipped','dropped','moved','override','withdrawn')),
  actor_id INTEGER, note TEXT NOT NULL DEFAULT '');
CREATE INDEX enrollment_events_enrollment ON enrollment_events(enrollment_id);
`},
	// Sessions, idempotency keys and the audit trail are kept by klar-go from here on.
	{Version: 4, Name: "klar_tables", SQL: `
INSERT INTO klar_audit(id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
  SELECT id,at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key FROM audit_log;
DROP TABLE audit_log;
DROP TABLE sessions;
DROP TABLE idempotency;
`},
	{Version: 5, Name: "timetable", SQL: `
CREATE TABLE meetings(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, section_id INTEGER NOT NULL REFERENCES sections(id),
  weekday INTEGER NOT NULL CHECK(weekday BETWEEN 1 AND 5), period_id INTEGER NOT NULL REFERENCES periods(id),
  length INTEGER NOT NULL CHECK(length IN (1,2)), room_id INTEGER REFERENCES rooms(id),
  effective_from TEXT NOT NULL, effective_to TEXT);
CREATE INDEX meetings_slot ON meetings(weekday, period_id, room_id);
CREATE INDEX meetings_section ON meetings(section_id);
CREATE TABLE calendar_events(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, title TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('holiday','exam','event','parents','deadline')),
  from_date TEXT NOT NULL, to_date TEXT NOT NULL, starts_min INTEGER, ends_min INTEGER,
  no_school INTEGER NOT NULL DEFAULT 0, audience TEXT NOT NULL DEFAULT 'all' CHECK(audience IN ('all','staff')),
  description TEXT NOT NULL DEFAULT '');
CREATE INDEX calendar_events_from ON calendar_events(from_date);
CREATE TABLE lessons(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, meeting_id INTEGER REFERENCES meetings(id),
  section_id INTEGER NOT NULL REFERENCES sections(id), date TEXT NOT NULL, period_id INTEGER NOT NULL REFERENCES periods(id),
  length INTEGER NOT NULL CHECK(length IN (1,2)), room_id INTEGER REFERENCES rooms(id), teacher_id INTEGER REFERENCES staff(id),
  status TEXT NOT NULL DEFAULT 'scheduled' CHECK(status IN ('scheduled','cancelled','substituted','moved')),
  cancel_reason TEXT NOT NULL DEFAULT '', calendar_event_id INTEGER REFERENCES calendar_events(id),
  substitute_id INTEGER REFERENCES staff(id), note TEXT NOT NULL DEFAULT '',
  register_status TEXT NOT NULL DEFAULT 'none' CHECK(register_status IN ('none','taken')),
  taken_by INTEGER REFERENCES users(id), taken_at TEXT, reminded_at TEXT,
  present_count INTEGER NOT NULL DEFAULT 0, absent_count INTEGER NOT NULL DEFAULT 0,
  late_count INTEGER NOT NULL DEFAULT 0, excused_count INTEGER NOT NULL DEFAULT 0,
  UNIQUE(meeting_id, date));
CREATE INDEX lessons_date_period ON lessons(date, period_id);
CREATE INDEX lessons_section_date ON lessons(section_id, date);
CREATE INDEX lessons_teacher_date ON lessons(teacher_id, date);
CREATE INDEX lessons_substitute_date ON lessons(substitute_id, date);
CREATE INDEX lessons_room_date ON lessons(room_id, date);
CREATE INDEX lessons_date_register ON lessons(date, register_status);
`},
	{Version: 6, Name: "attendance", SQL: attendanceSQL},
	{Version: 7, Name: "gradebook", SQL: gradebookSQL},
	{Version: 8, Name: "report_cards", SQL: reportCardSQL},
	{Version: 9, Name: "notifications", SQL: notificationsSQL},
	{Version: 10, Name: "messages", SQL: messagesSQL},
	{Version: 11, Name: "followups", SQL: followupsSQL},
	{Version: 12, Name: "cover", SQL: coverSQL},
	{Version: 13, Name: "admissions", SQL: admissionsSQL},
	{Version: 14, Name: "calendar", SQL: calendarSQL},
	{Version: 15, Name: "reissue", SQL: reissueSQL},
	{Version: 16, Name: "fees", SQL: feesSQL},
	{Version: 17, Name: "attendance_speed", SQL: attendanceSpeedSQL},
	{Version: 18, Name: "unmarked_sections", SQL: unmarkedSectionsSQL},
	{Version: 19, Name: "personal_data_in_klar", SQL: personalSQL, After: rewordNotifications},
}
