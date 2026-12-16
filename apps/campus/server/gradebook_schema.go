package main

// gradebookSQL is migration 7 (S15): the grade scale, the categories of a section, its assessments
// and the scores. Weights are whole percent, points are tenths of a point (3.2).
const gradebookSQL = `
CREATE TABLE grade_scales(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, name TEXT NOT NULL, pass_mark TEXT NOT NULL);
CREATE TABLE grade_bands(
  id INTEGER PRIMARY KEY, scale_id INTEGER NOT NULL REFERENCES grade_scales(id) ON DELETE CASCADE,
  mark TEXT NOT NULL, min_bp INTEGER NOT NULL);
CREATE INDEX grade_bands_scale ON grade_bands(scale_id);
CREATE TABLE grade_categories(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, section_id INTEGER NOT NULL REFERENCES sections(id),
  name TEXT NOT NULL, weight INTEGER NOT NULL CHECK(weight BETWEEN 0 AND 100),
  drop_lowest INTEGER NOT NULL DEFAULT 0, position INTEGER NOT NULL DEFAULT 0);
CREATE INDEX grade_categories_section ON grade_categories(section_id);
CREATE TABLE assessments(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, section_id INTEGER NOT NULL REFERENCES sections(id),
  category_id INTEGER NOT NULL REFERENCES grade_categories(id), title TEXT NOT NULL,
  max_points_x10 INTEGER NOT NULL CHECK(max_points_x10 BETWEEN 10 AND 2000), due_on TEXT,
  counts INTEGER NOT NULL DEFAULT 1, published INTEGER NOT NULL DEFAULT 1, position INTEGER NOT NULL DEFAULT 0);
CREATE INDEX assessments_section ON assessments(section_id, position);
CREATE INDEX assessments_category ON assessments(category_id);
CREATE TABLE scores(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  assessment_id INTEGER NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,
  student_id INTEGER NOT NULL REFERENCES students(id), points_x10 INTEGER,
  flag TEXT NOT NULL DEFAULT 'none' CHECK(flag IN ('none','missing','excused','late')), comment TEXT NOT NULL DEFAULT '',
  UNIQUE(assessment_id, student_id));
CREATE INDEX scores_student ON scores(student_id);
CREATE INDEX scores_assessment ON scores(assessment_id);
`
