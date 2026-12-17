package main

// messagesSQL is migration 10 (S25): messages to guardians. A sent message and its recipient
// list never change, except `read_at` (and the count that follows it).
const messagesSQL = `
CREATE TABLE messages(
  id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1,
  subject TEXT NOT NULL, body TEXT NOT NULL, subject_nb TEXT NOT NULL DEFAULT '', body_nb TEXT NOT NULL DEFAULT '',
  sender_id INTEGER NOT NULL REFERENCES users(id), status TEXT NOT NULL CHECK(status IN ('draft','sent')),
  audience TEXT NOT NULL DEFAULT '[]', created_at TEXT NOT NULL, sent_at TEXT,
  recipient_count INTEGER NOT NULL DEFAULT 0, read_count INTEGER NOT NULL DEFAULT 0);
CREATE INDEX messages_status_sent ON messages(status, sent_at);
CREATE INDEX messages_sender ON messages(sender_id);
CREATE TABLE message_recipients(
  message_id INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  guardian_id INTEGER NOT NULL REFERENCES guardians(id), student_id INTEGER NOT NULL REFERENCES students(id),
  read_at TEXT, PRIMARY KEY(message_id, guardian_id));
CREATE INDEX message_recipients_guardian ON message_recipients(guardian_id, read_at);
`
