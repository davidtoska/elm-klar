package main

import (
	"strconv"
	"time"
)

// Moments are stored as UTC RFC 3339 text in one fixed-width form (COMMON 1.2) and sent
// as Unix milliseconds in a field whose name ends in At (COMMON 1.11). These helpers are
// the only place the two forms meet.

// millis turns a stored moment into Unix milliseconds; a text that is not a moment is 0.
func millis(stored string) int64 {
	t, err := time.Parse(timeLayout, stored)
	if err != nil {
		return 0
	}
	return t.UnixMilli()
}

// fromMillis turns Unix milliseconds back into the moment, in UTC.
func fromMillis(ms int64) time.Time { return time.UnixMilli(ms).UTC() }

// stamp is the stored text of a moment.
const timeLayout = "2006-01-02T15:04:05Z"

func stamp(t time.Time) string { return t.UTC().Format(timeLayout) }

// moment is a stored moment inside an answer struct: it scans from the database as the
// stored text and writes itself to JSON as a number of milliseconds.
type moment string

func (m moment) MarshalJSON() ([]byte, error) {
	return strconv.AppendInt(nil, millis(string(m)), 10), nil
}

// UnmarshalJSON accepts milliseconds (and null) so a record that carries a moment can be
// sent back whole; the server never trusts the value, it keeps the stored one.
func (m *moment) UnmarshalJSON(b []byte) error {
	if n, err := strconv.ParseInt(string(b), 10, 64); err == nil {
		*m = moment(stamp(fromMillis(n)))
	}
	return nil
}
