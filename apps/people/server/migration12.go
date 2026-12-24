package main

// migration12 is S18b: documents of people, their bytes in the same database so a refused
// upload leaves nothing behind. leave_request_id joins a medical certificate to the sick
// leave it covers. New onboarding runs ask for the signed contract as a document; runs that
// have started keep the copy of the template they began with.
const migration12 = `
CREATE TABLE documents(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	category TEXT NOT NULL CHECK(category IN ('contract','certificate','identity','medical','policy','other')),
	title TEXT NOT NULL,
	file_name TEXT NOT NULL,
	mime TEXT NOT NULL,
	size INTEGER NOT NULL,
	sha256 TEXT NOT NULL,
	content BLOB NOT NULL,
	expires_on TEXT NOT NULL DEFAULT '',
	for_employee INTEGER NOT NULL DEFAULT 1,
	leave_request_id INTEGER REFERENCES leave_requests(id),
	uploaded_by INTEGER NOT NULL,
	uploaded_at TEXT NOT NULL,
	deleted_at TEXT);
CREATE INDEX documents_employee ON documents(employee_id, uploaded_at);
CREATE INDEX documents_expires ON documents(expires_on);
CREATE INDEX documents_uploaded ON documents(uploaded_at, id) WHERE deleted_at IS NULL;
CREATE INDEX documents_leave ON documents(leave_request_id) WHERE leave_request_id IS NOT NULL;
UPDATE checklist_templates SET version=version+1,
	items=json_set(items,'$.before[0].kind','document','$.before[0].param','contract')
	WHERE kind='onboarding' AND json_extract(items,'$.before[0].id')='contract';
`
