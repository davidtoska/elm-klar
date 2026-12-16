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
