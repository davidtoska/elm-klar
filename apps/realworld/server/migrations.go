package main

import klar "github.com/davidtoska/elm-klar/klar-go"

// migrations is the schema, run by klar's migration runner. Version 1 is the schema the app
// made itself before klar-go, all IF NOT EXISTS, so a database from an older build is
// taken over unchanged.
var migrations = []klar.Migration{{Version: 1, Name: "realworld_schema", SQL: `
CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY, username TEXT NOT NULL UNIQUE COLLATE NOCASE, email TEXT NOT NULL UNIQUE COLLATE NOCASE, bio TEXT NOT NULL DEFAULT '', image TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS sessions(token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS articles(id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, author_id INTEGER NOT NULL REFERENCES users(id), title TEXT NOT NULL, description TEXT NOT NULL, body TEXT NOT NULL, created TEXT NOT NULL, updated TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS tags(article_id INTEGER NOT NULL REFERENCES articles(id) ON DELETE CASCADE, tag TEXT NOT NULL, PRIMARY KEY(article_id,tag));
CREATE TABLE IF NOT EXISTS favorites(user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, article_id INTEGER NOT NULL REFERENCES articles(id) ON DELETE CASCADE, PRIMARY KEY(user_id,article_id));
CREATE TABLE IF NOT EXISTS follows(follower_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, author_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, PRIMARY KEY(follower_id,author_id), CHECK(follower_id<>author_id));
CREATE TABLE IF NOT EXISTS comments(id INTEGER PRIMARY KEY, article_id INTEGER NOT NULL REFERENCES articles(id) ON DELETE CASCADE, author_id INTEGER NOT NULL REFERENCES users(id), body TEXT NOT NULL, created TEXT NOT NULL, updated TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS articles_recent ON articles(created DESC, id DESC);
CREATE TABLE IF NOT EXISTS idempotency(key TEXT PRIMARY KEY, scope TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS tags_name ON tags(tag);
CREATE INDEX IF NOT EXISTS comments_article ON comments(article_id);`}, {Version: 2, Name: "retire_own_sessions", SQL: `
-- klar-go keeps sessions (klar_sessions) and replayed changes (klar_idempotency) itself. The old
-- tables held no audit rows; the old sessions end, so everyone signs in again once.
DROP TABLE IF EXISTS sessions;
DROP TABLE IF EXISTS idempotency;`}}
