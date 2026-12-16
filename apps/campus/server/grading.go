package main

import "sort"

// The grading arithmetic of 5.3. It is the same, integer for integer, as src/Grading.elm; both are
// tested with the same 14 fixtures. Points are tenths of a point, shares are basis points.

type gradeCategory struct {
	ID         int64
	Weight     int
	DropLowest int
}

type gradeAssessment struct {
	ID         int64
	CategoryID int64
	MaxX10     int
	Position   int
	Counts     bool
}

// gradeScore is one score: points is nil when the cell is empty.
type gradeScore struct {
	Points *int
	Flag   string
}

type gradeBand struct {
	Mark  string
	MinBp int
}

// counted: an assessment counts for a student when it counts at all and the score has points or the
// flag missing (zero points).
func (s gradeScore) counted() (points int, ok bool) {
	if s.Points != nil {
		return *s.Points, true
	}
	if s.Flag == "missing" {
		return 0, true
	}
	return 0, false
}

// courseBp is the weighted result of a student in basis points, ok false when nothing counts.
func courseBp(cats []gradeCategory, assessments []gradeAssessment, scores map[int64]gradeScore) (int, bool) {
	sumW, sumWC := 0, 0
	for _, c := range cats {
		type item struct {
			a gradeAssessment
			p int
		}
		var items []item
		for _, a := range assessments {
			if a.CategoryID != c.ID || !a.Counts {
				continue
			}
			if p, ok := scores[a.ID].counted(); ok {
				items = append(items, item{a, p})
			}
		}
		if len(items) == 0 {
			continue
		}
		// the lowest ratio first; then the larger maximum, the lower position, the lower id
		sort.Slice(items, func(i, j int) bool {
			x, y := items[i], items[j]
			if l, r := x.p*y.a.MaxX10, y.p*x.a.MaxX10; l != r {
				return l < r
			}
			if x.a.MaxX10 != y.a.MaxX10 {
				return x.a.MaxX10 > y.a.MaxX10
			}
			if x.a.Position != y.a.Position {
				return x.a.Position < y.a.Position
			}
			return x.a.ID < y.a.ID
		})
		for d := 0; d < c.DropLowest && len(items) > 1; d++ {
			items = items[1:]
		}
		sumP, sumM := 0, 0
		for _, it := range items {
			sumP += it.p
			sumM += it.a.MaxX10
		}
		catBp := (2*10000*sumP + sumM) / (2 * sumM)
		sumW += c.Weight
		sumWC += c.Weight * catBp
	}
	if sumW == 0 {
		return 0, false
	}
	return (2*sumWC + sumW) / (2 * sumW), true
}

// shownTenths is the percent as the screen shows it, in tenths of a percent.
func shownTenths(bp int) int { return (bp + 5) / 10 }

// markOf is the band with the highest minimum at or under the shown percent. bands run from the
// highest minimum down.
func markOf(bands []gradeBand, shown int) string {
	for _, b := range bands {
		if b.MinBp <= shown*10 {
			return b.Mark
		}
	}
	return ""
}

// defaultBands is the scale used when the school has none (the seeded scale 6 to 1).
var defaultBands = []gradeBand{{"6", 9000}, {"5", 7700}, {"4", 6200}, {"3", 4700}, {"2", 3300}, {"1", 0}}

type gradeScale struct {
	Name     string
	PassMark string
	Bands    []gradeBand
}

func loadScale(db DB) gradeScale {
	sc := gradeScale{Name: "1-6", PassMark: "2", Bands: defaultBands}
	var id int64
	if db.QueryRow(`SELECT grade_scale_id FROM school_settings WHERE id=1`).Scan(&id) != nil || id == 0 {
		return sc
	}
	if db.QueryRow(`SELECT name,pass_mark FROM grade_scales WHERE id=?`, id).Scan(&sc.Name, &sc.PassMark) != nil {
		return sc
	}
	rows, err := db.Query(`SELECT mark,min_bp FROM grade_bands WHERE scale_id=? ORDER BY min_bp DESC`, id)
	if err != nil {
		return sc
	}
	defer rows.Close()
	var bands []gradeBand
	for rows.Next() {
		var b gradeBand
		if rows.Scan(&b.Mark, &b.MinBp) == nil {
			bands = append(bands, b)
		}
	}
	if len(bands) > 0 {
		sc.Bands = bands
	}
	return sc
}
