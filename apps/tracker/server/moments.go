package main

import (
	"encoding/json"
	"strconv"
	"time"
)

// Moment is a stored RFC 3339 instant ("" for none). On the wire it is Unix milliseconds, the one
// time format of the API (null when empty); the database keeps the text so ordering stays textual.
type Moment string

func (m Moment) MarshalJSON() ([]byte, error) {
	if m == "" {
		return []byte("null"), nil
	}
	t, err := time.Parse(time.RFC3339, string(m))
	if err != nil {
		return []byte("null"), nil
	}
	return []byte(strconv.FormatInt(t.UnixMilli(), 10)), nil
}

func (m *Moment) UnmarshalJSON(b []byte) error {
	var ms *int64
	if err := json.Unmarshal(b, &ms); err != nil {
		return err
	}
	if ms == nil {
		*m = ""
		return nil
	}
	*m = Moment(stamp(time.UnixMilli(*ms)))
	return nil
}

// ZoneChange is one moment where the offset of the zone changes (summer time begins or ends).
type ZoneChange struct {
	At            int64 `json:"at"`
	OffsetMinutes int   `json:"offsetMinutes"`
}

// ZoneInfo is the zone of the whole app with its offset changes, so the client needs no zone data.
type ZoneInfo struct {
	Name          string       `json:"name"`
	OffsetMinutes int          `json:"offsetMinutes"` // the offset at the start of the window
	Changes       []ZoneChange `json:"changes"`
}

func offsetMinutes(t time.Time) int {
	_, off := t.In(oslo).Zone()
	return off / 60
}

// zoneInfo lists the offset changes from one year before now to two years after: three years.
func zoneInfo(now time.Time) ZoneInfo {
	start := now.AddDate(-1, 0, 0).Truncate(time.Hour)
	end := now.AddDate(2, 0, 0)
	z := ZoneInfo{Name: "Europe/Oslo", OffsetMinutes: offsetMinutes(start), Changes: []ZoneChange{}}
	prev := start
	for t := start.Add(24 * time.Hour); !t.After(end); t = t.Add(24 * time.Hour) {
		if offsetMinutes(t) != offsetMinutes(prev) {
			lo, hi := prev, t // the change lies in (lo, hi]
			for hi.Sub(lo) > time.Second {
				mid := lo.Add(hi.Sub(lo) / 2)
				if offsetMinutes(mid) == offsetMinutes(lo) {
					lo = mid
				} else {
					hi = mid
				}
			}
			z.Changes = append(z.Changes, ZoneChange{At: hi.Truncate(time.Second).UnixMilli(), OffsetMinutes: offsetMinutes(hi)})
		}
		prev = t
	}
	return z
}
