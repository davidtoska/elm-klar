package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"time"

	_ "modernc.org/sqlite"
)

type object = map[string]any

type user struct {
	Name     string `json:"name"`
	Email    string `json:"email"`
	Salt     string `json:"salt"`
	Hash     string `json:"hash"`
	TimeZone string `json:"timeZone"`
}

type calendar struct {
	External    bool              `json:"external,omitempty"`
	ID          string            `json:"id"`
	Etag        string            `json:"etag"`
	Summary     string            `json:"summary"`
	Description string            `json:"description"`
	TimeZone    string            `json:"timeZone"`
	ACL         []object          `json:"acl"`
	Events      map[string]object `json:"events,omitempty"`
}

// state is the legacy aggregate the legacy handlers work on (state.go reads and writes
// it row by row). SQLite keeps independently keyed resources; arbitrary Google event
// fields survive round trips unchanged.
type state struct {
	Users     []*user
	Calendars map[string]*calendar
	Prefs     map[string]map[string]object
	seen      *stateRows // the rows this state was read from; nil for a new state
}

func emptyState() *state {
	return &state{Users: []*user{}, Calendars: map[string]*calendar{}, Prefs: map[string]map[string]object{}}
}

type store struct {
	db        *sql.DB
	clock     func() time.Time // nil: the real clock
	cache     stateCache       // the aggregate's rows at one state_version (state.go)
	seedSize  string           // small, standard (default) or full
	seedRNG   *pcg
	noCompany bool     // tests: leave out the company and meetings parts (an "old" database)
	seedLog   []string // how long each part of the last fresh seed took (TestSeedFullOnce logs it)
}

func openStore(filename string) (*store, error) { return openStoreWith("sqlite", filename) }

// openStoreWith opens the store through a named database/sql driver (tests wrap the
// SQLite driver to count queries).
func openStoreWith(driverName, filename string) (*store, error) {
	if filename != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(filename), 0700); err != nil {
			return nil, err
		}
	}
	// 64 MB of pages: a year of the full company is read by the reports, and 2 MB would read it twice.
	db, err := sql.Open(driverName, filename+"?_txlock=immediate&_pragma=busy_timeout(5000)&_pragma=cache_size(-65536)&_pragma=temp_store(2)")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	s := &store{db: db}
	_, err = db.Exec(`PRAGMA busy_timeout=5000;
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS users (email TEXT PRIMARY KEY, record TEXT NOT NULL CHECK(json_valid(record)));
CREATE TABLE IF NOT EXISTS calendars (id TEXT PRIMARY KEY, record TEXT NOT NULL CHECK(json_valid(record)));
CREATE TABLE IF NOT EXISTS events (calendar_id TEXT NOT NULL, id TEXT NOT NULL, record TEXT NOT NULL CHECK(json_valid(record)), PRIMARY KEY(calendar_id,id));
CREATE TABLE IF NOT EXISTS preferences (email TEXT NOT NULL, calendar_id TEXT NOT NULL, record TEXT NOT NULL CHECK(json_valid(record)), PRIMARY KEY(email,calendar_id));
CREATE TABLE IF NOT EXISTS sessions (token TEXT PRIMARY KEY, email TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS idempotency (key TEXT PRIMARY KEY, scope TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);`)
	if err != nil {
		db.Close()
		return nil, err
	}
	if err = s.initializeConnections(); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

func (s *store) initialized() (bool, error) {
	var count int
	err := s.db.QueryRow("SELECT COUNT(*) FROM metadata WHERE key='initialized'").Scan(&count)
	return count > 0, err
}

func (s *store) load() (*state, error) {
	return loadState(s.db)
}

type queryer interface {
	Query(string, ...any) (*sql.Rows, error)
}

// initialize creates the legacy tables (version 1), runs the migrations, then seeds or
// imports: from N6a seeding writes events through putEvent, which needs the migrated
// columns. Last it extends the occurrence horizon when less than 12 months remain.
func (s *store) initialize(legacy string, demo bool) error {
	if err := s.createWorkplaceTables(); err != nil {
		return err
	}
	if err := s.migrate(); err != nil {
		return err
	}
	finish := func() error { return nil }
	if demo {
		if err := s.initSeedHorizon(); err != nil {
			return err
		}
		done, err := s.initialized()
		if err != nil {
			return err
		}
		if !done {
			if finish, err = s.startBulkSeed(); err != nil {
				return err
			}
		}
	}
	err := s.seedAll(legacy, demo)
	if end := finish(); err == nil {
		err = end
	}
	if err != nil {
		return err
	}
	_, err = s.extendHorizon(s.now())
	return err
}

// seedAll imports or seeds the calendar, the work register and (demo) the company parts.
func (s *store) seedAll(legacy string, demo bool) error {
	if err := s.initializeCalendar(legacy, demo); err != nil {
		return err
	}
	if err := s.initializeWorkplace(demo); err != nil {
		return err
	}
	if demo && !s.noCompany {
		if err := s.seedCompanyAndMeetings(); err != nil {
			return err
		}
	}
	return s.createDeferredIndexes()
}

// now is the store's clock: the --clock flag in demo mode, otherwise the real one.
func (s *store) now() time.Time {
	if s.clock != nil {
		return s.clock()
	}
	return time.Now()
}

func (s *store) initializeCalendar(legacy string, demo bool) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var count int
	if err = tx.QueryRow("SELECT COUNT(*) FROM metadata WHERE key='initialized'").Scan(&count); err != nil {
		return err
	}
	if count > 0 {
		return nil
	}
	sessions := map[string]string{}
	finish := func(d *state) error {
		if err := saveState(tx, d); err != nil {
			return err
		}
		if err := putStagedEvents(tx, d); err != nil {
			return err
		}
		// sessions of an imported store, by SQL (they are not part of the aggregate)
		tokens := make([]string, 0, len(sessions))
		for token := range sessions {
			tokens = append(tokens, token)
		}
		sort.Strings(tokens)
		for _, token := range tokens {
			if err := insertSession(tx, token, sessions[token], s.now().Unix()); err != nil {
				return err
			}
		}
		return tx.Commit()
	}
	d := emptyState()
	if legacy != "" {
		raw, readErr := os.ReadFile(legacy)
		if readErr == nil {
			var file legacyStore
			if err = json.Unmarshal(raw, &file); err != nil {
				return fmt.Errorf("legacy calendar store %s: %w", legacy, err)
			}
			if file.Users != nil {
				d.Users = file.Users
			}
			if file.Sessions != nil {
				sessions = file.Sessions
			}
			if file.Calendars != nil {
				d.Calendars = file.Calendars
			}
			if file.Prefs != nil {
				d.Prefs = file.Prefs
			}
			for _, u := range d.Users {
				if u == nil || u.Email == "" {
					return fmt.Errorf("invalid legacy calendar user")
				}
			}
			for id, c := range d.Calendars {
				if c == nil || c.ID != id {
					return fmt.Errorf("invalid legacy calendar %q", id)
				}
				if c.Events == nil {
					c.Events = map[string]object{}
				}
			}
			if demo && len(d.Users) == 0 && len(d.Calendars) == 0 && len(sessions) == 0 && len(d.Prefs) == 0 {
				if err = seedDemo(d, s.now().In(location("Europe/Oslo")), s.rng()); err != nil {
					return err
				}
			}
			return finish(d)
		}
		if !os.IsNotExist(readErr) {
			return readErr
		}
	}
	if demo {
		if err = seedDemo(d, s.now().In(location("Europe/Oslo")), s.rng()); err != nil {
			return err
		}
	}
	return finish(d)
}
