package main

// The demo seed (N7a). Every id and etag of a seeded row comes from one PCG stream, never
// from newID(), so two runs with the same clock write the same events. The parts are
// gated by metadata keys (company-v1, meetings-v1) so that an existing database made by
// the old seed is topped up at start.

import (
	"database/sql"
	"encoding/hex"
	"fmt"
	"strconv"
	"time"
)

// pcg is PCG-XSH-RR 64/32 (seed 20260101, sequence 7 for the demo).
type pcg struct{ state, inc uint64 }

func newPCG(seed, seq uint64) *pcg {
	p := &pcg{inc: seq<<1 | 1}
	p.next()
	p.state += seed
	p.next()
	return p
}

func (p *pcg) next() uint32 {
	old := p.state
	p.state = old*6364136223846793005 + p.inc
	xorshifted := uint32(((old >> 18) ^ old) >> 27)
	rot := uint32(old >> 59)
	return (xorshifted >> rot) | (xorshifted << ((-rot) & 31))
}

func (p *pcg) intn(n int) int {
	if n <= 1 {
		return 0
	}
	return int(p.next() % uint32(n))
}

// id is 24 hex characters, the shape of newID().
func (p *pcg) id() string {
	var raw [12]byte
	for i := 0; i < 12; i += 4 {
		v := p.next()
		raw[i], raw[i+1], raw[i+2], raw[i+3] = byte(v), byte(v>>8), byte(v>>16), byte(v>>24)
	}
	return hex.EncodeToString(raw[:])
}

func (p *pcg) etag() string { return `"` + p.id() + `"` }

// stampSeedEvent replaces the random id, etag and iCalUID shapeEvent made.
func stampSeedEvent(ev object, rng *pcg) {
	id := rng.id()
	ev["id"] = id
	ev["etag"] = rng.etag()
	ev["iCalUID"] = id + "@calendar.local"
}

func (s *store) rng() *pcg {
	if s.seedRNG == nil {
		s.seedRNG = newPCG(20260101, 7)
	}
	return s.seedRNG
}

// seedSpec is one column of the size table of the plan, section 3.
type seedSpec struct {
	synthetic                                   int // directory people besides the six personas
	tasks                                       int
	calendarPeople                              int
	sites, rooms                                int
	backMonths                                  int
	aheadMonths                                 int
	minMonths                                   int
	departmentMeetings                          bool // the 2 400 meetings of the old seed
	singles, exceptions, auditRows, outOfOffice int
}

var seedSizes = map[string]seedSpec{
	"small":    {synthetic: 54, tasks: 400, calendarPeople: 24, sites: 3, rooms: 10, backMonths: 6, aheadMonths: 7, minMonths: 6, singles: 120, exceptions: 12, auditRows: 200, outOfOffice: 20},
	"standard": {synthetic: 5000, tasks: 30000, calendarPeople: 60, sites: 6, rooms: 20, backMonths: 24, aheadMonths: 18, minMonths: 12, departmentMeetings: true, singles: 2900, exceptions: 30, auditRows: 1000, outOfOffice: 150},
	"full":     {synthetic: 5000, tasks: 30000, calendarPeople: 1200, sites: 6, rooms: 80, backMonths: 24, aheadMonths: 18, minMonths: 12, departmentMeetings: true, singles: 12000, exceptions: 600, auditRows: 20000, outOfOffice: 3000},
}

func seedSpecOf(size string) seedSpec {
	if spec, ok := seedSizes[size]; ok {
		return spec
	}
	return seedSizes["standard"]
}

// syntheticIndex maps the n-th directory person to the number of the address
// employeeNNNN. The small size keeps the last one (employee5000, Gro Aasen).
func (sp seedSpec) syntheticIndex(n int) int {
	if sp.synthetic < 5000 && n == sp.synthetic-1 {
		return 4999
	}
	return n
}

// initSeedHorizon fixes the occurrence horizon of a new demo database to the size's
// window around the seed clock before anything writes an event.
func (s *store) initSeedHorizon() error {
	spec := seedSpecOf(s.seedSize)
	now := s.now()
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var have int
	if err = tx.QueryRow("SELECT COUNT(*) FROM metadata WHERE key IN ('occurrence_horizon','occurrence_horizon_start')").Scan(&have); err != nil {
		return err
	}
	if have == 0 {
		if err = setHorizon(tx, now.AddDate(0, -spec.backMonths, 0).Unix(), now.AddDate(0, spec.aheadMonths, 0).Unix()); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// deferredIndexes are the indexes of the migrations "occurrences" and "attendees" that no
// seed query reads. A fresh seed drops them and builds each once after the last row, which
// is faster than keeping them up to date row by row and leaves their pages full. Startup
// recreates a missing one (a seed that stopped half way). Same definitions as the migrations.
var deferredIndexes = []struct{ name, sql string }{
	{"occurrences_calendar_start", "CREATE INDEX IF NOT EXISTS occurrences_calendar_start ON occurrences(calendar_id,start_utc)"},
	{"occurrences_window", "CREATE INDEX IF NOT EXISTS occurrences_window ON occurrences(start_utc,calendar_id,event_id,end_utc,busy,all_day,local_date)"},
	{"occurrences_calendar_end", "CREATE INDEX IF NOT EXISTS occurrences_calendar_end ON occurrences(calendar_id,end_utc)"},
	{"event_attendees_response", "CREATE INDEX IF NOT EXISTS event_attendees_response ON event_attendees(email,response)"},
}

func (s *store) createDeferredIndexes() error {
	for _, ix := range deferredIndexes {
		if _, err := s.db.Exec(ix.sql); err != nil {
			return err
		}
	}
	return nil
}

// seedCompanyAndMeetings runs the seed parts. When the meetings part has not run yet, the
// deferred indexes are dropped first and built at the end. Each part is still one
// transaction behind its gate.
func (s *store) seedCompanyAndMeetings() error {
	var fresh int
	if err := s.db.QueryRow("SELECT COUNT(*) FROM metadata WHERE key='meetings-v1'").Scan(&fresh); err != nil {
		return err
	}
	parts := []struct {
		name string
		run  func() error
	}{{"company", s.seedCompany}, {"meetings", s.seedMeetings}, {"more", s.seedMore}}
	s.seedLog = nil
	timed := func(name string, run func() error) error {
		start := time.Now()
		err := run()
		s.seedLog = append(s.seedLog, fmt.Sprintf("%s %.1f s", name, time.Since(start).Seconds()))
		return err
	}
	if fresh > 0 {
		for _, p := range parts {
			if err := p.run(); err != nil {
				return err
			}
		}
		return nil
	}
	for _, ix := range deferredIndexes {
		if _, err := s.db.Exec("DROP INDEX IF EXISTS " + ix.name); err != nil {
			return err
		}
	}
	for _, p := range parts {
		if err := timed(p.name, p.run); err != nil {
			return err
		}
	}
	return timed("indexes", s.createDeferredIndexes)
}

// startBulkSeed prepares a new demo database (no "initialized" key yet) for the seed: a
// 256 MB page cache, no rollback journal on disk and no fsync, so 200 000 rows are written
// once instead of to the WAL and again to the file. A seed that stops half way leaves a
// database to delete, as before. finish puts back WAL, fsync and the cache; at the full
// size it first rewrites the file with 16 KB pages (VACUUM), which packs the large event
// and task records (two 1.2 KB records fill a 4 KB page to 60 %) and the B-trees that grew
// in key order.
func (s *store) startBulkSeed() (finish func() error, err error) {
	var synchronous, cacheSize int
	if err = s.db.QueryRow("PRAGMA synchronous").Scan(&synchronous); err != nil {
		return nil, err
	}
	if err = s.db.QueryRow("PRAGMA cache_size").Scan(&cacheSize); err != nil {
		return nil, err
	}
	if _, err = s.db.Exec("PRAGMA journal_mode=MEMORY; PRAGMA synchronous=OFF; PRAGMA cache_size=-262144"); err != nil {
		return nil, err
	}
	return func() error {
		var err error
		if s.seedSize == "full" {
			start := time.Now()
			_, err = s.db.Exec("PRAGMA page_size=16384; VACUUM")
			s.seedLog = append(s.seedLog, fmt.Sprintf("vacuum %.1f s", time.Since(start).Seconds()))
		}
		if _, restore := s.db.Exec(fmt.Sprintf("PRAGMA journal_mode=WAL; PRAGMA synchronous=%d; PRAGMA cache_size=%d", synchronous, cacheSize)); err == nil {
			err = restore
		}
		return err
	}, nil
}

// metadataSet reports whether a gate key exists, and sets it.
func gateDone(tx *sql.Tx, key string) (bool, error) {
	var n int
	err := tx.QueryRow("SELECT COUNT(*) FROM metadata WHERE key=?", key).Scan(&n)
	return n > 0, err
}

func gateSet(tx *sql.Tx, key, value string) error {
	_, err := tx.Exec("INSERT OR REPLACE INTO metadata(key,value) VALUES(?,?)", key, value)
	return err
}

func pad(n, width int) string { return fmt.Sprintf("%0*d", width, n) }

var _ = strconv.Itoa
var _ = time.Now
