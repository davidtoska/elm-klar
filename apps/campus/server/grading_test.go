package main

import "testing"

// fxItem is one assessment of a fixture: its category (0-based), maximum and points in tenths, the
// flag, and whether it counts. points < 0 means no score. tests/GradingTest.elm holds the same list.
type fxItem struct {
	cat, max, points int
	flag             string
	noCount          bool
}

type fixture struct {
	name  string
	cats  [][2]int // weight, drop lowest
	items []fxItem
	bp    int // -1: nothing counts
	shown int
	mark  string
}

var gradingFixtures = []fixture{
	{"full marks", [][2]int{{100, 0}}, []fxItem{{0, 1000, 1000, "", false}}, 10000, 1000, "6"},
	{"nothing to count", [][2]int{{100, 0}}, nil, -1, 0, ""},
	{"an empty category is left out", [][2]int{{60, 0}, {40, 0}}, []fxItem{{0, 1000, 700, "", false}}, 7000, 700, "4"},
	{"a third rounds down", [][2]int{{100, 0}}, []fxItem{{0, 30, 10, "", false}}, 3333, 333, "2"},
	{"a tie rounds half up", [][2]int{{100, 0}}, []fxItem{{0, 32, 1, "", false}}, 313, 31, "1"},
	{"8995 is shown as 90.0 and has mark 6", [][2]int{{100, 0}}, []fxItem{{0, 2000, 1799, "", false}}, 8995, 900, "6"},
	{"8994 is shown as 89.9 and has mark 5", [][2]int{{100, 0}}, []fxItem{{0, 2000, 1800, "", false}, {0, 2000, 1800, "", false}, {0, 1000, 897, "", false}}, 8994, 899, "5"},
	{"excused is left out", [][2]int{{100, 0}}, []fxItem{{0, 1000, 800, "", false}, {0, 1000, -1, "excused", false}}, 8000, 800, "5"},
	{"missing counts as zero", [][2]int{{100, 0}}, []fxItem{{0, 1000, 800, "", false}, {0, 1000, -1, "missing", false}}, 4000, 400, "2"},
	{"an unscored and an uncounted assessment are left out", [][2]int{{100, 0}}, []fxItem{{0, 1000, 800, "", false}, {0, 1000, -1, "", false}, {0, 1000, 500, "", true}}, 8000, 800, "5"},
	{"the upper bound: 50 assessments of 200 points", [][2]int{{100, 0}}, fiftyFull(), 10000, 1000, "6"},
	{"drop lowest", [][2]int{{100, 1}}, []fxItem{{0, 1000, 500, "", false}, {0, 1000, 900, "", false}, {0, 1000, 700, "", false}}, 8000, 800, "5"},
	{"a tie in drop lowest drops the larger maximum", [][2]int{{100, 1}}, []fxItem{{0, 1000, 500, "", false}, {0, 2000, 1000, "", false}, {0, 1000, 1000, "", false}}, 7500, 750, "4"},
	{"two weighted categories", [][2]int{{60, 0}, {40, 0}}, []fxItem{{0, 1000, 1000, "", false}, {1, 1000, 500, "", false}}, 8000, 800, "5"},
}

func fiftyFull() []fxItem {
	out := make([]fxItem, 50)
	for i := range out {
		out[i] = fxItem{0, 2000, 2000, "", false}
	}
	return out
}

func (f fixture) compute() (int, bool) {
	var cats []gradeCategory
	for i, c := range f.cats {
		cats = append(cats, gradeCategory{ID: int64(i + 1), Weight: c[0], DropLowest: c[1]})
	}
	var as []gradeAssessment
	scores := map[int64]gradeScore{}
	for i, it := range f.items {
		id := int64(i + 1)
		as = append(as, gradeAssessment{ID: id, CategoryID: int64(it.cat + 1), MaxX10: it.max, Position: i + 1, Counts: !it.noCount})
		sc := gradeScore{Flag: it.flag}
		if it.points >= 0 {
			p := it.points
			sc.Points = &p
		}
		scores[id] = sc
	}
	return courseBp(cats, as, scores)
}

func TestGradingFixtures(t *testing.T) {
	if len(gradingFixtures) != 14 {
		t.Fatalf("%d fixtures, want 14", len(gradingFixtures))
	}
	for _, f := range gradingFixtures {
		bp, ok := f.compute()
		if f.bp < 0 {
			if ok {
				t.Errorf("%s: got %d, want nothing", f.name, bp)
			}
			continue
		}
		if !ok || bp != f.bp {
			t.Errorf("%s: bp %d (%v), want %d", f.name, bp, ok, f.bp)
			continue
		}
		if s := shownTenths(bp); s != f.shown {
			t.Errorf("%s: shown %d, want %d", f.name, s, f.shown)
		}
		if m := markOf(defaultBands, shownTenths(bp)); m != f.mark {
			t.Errorf("%s: mark %s, want %s", f.name, m, f.mark)
		}
	}
}

func TestDropLowestOrder(t *testing.T) {
	// equal ratio and equal maximum: the lower position goes first, so the later one stays
	cats := []gradeCategory{{ID: 1, Weight: 100, DropLowest: 1}}
	p5, p9 := 500, 900
	as := []gradeAssessment{{ID: 7, CategoryID: 1, MaxX10: 1000, Position: 2, Counts: true}, {ID: 3, CategoryID: 1, MaxX10: 1000, Position: 1, Counts: true}}
	scores := map[int64]gradeScore{7: {Points: &p5}, 3: {Points: &p5}}
	if bp, _ := courseBp(cats, as, scores); bp != 5000 {
		t.Errorf("two equal scores: %d", bp)
	}
	scores[7] = gradeScore{Points: &p9}
	if bp, _ := courseBp(cats, as, scores); bp != 9000 {
		t.Errorf("the lowest of two is dropped: %d", bp)
	}
	// a single counted assessment is never dropped
	if bp, ok := courseBp(cats, as[:1], scores); !ok || bp != 9000 {
		t.Errorf("one assessment: %d %v", bp, ok)
	}
}

func TestExcusedLeftOutMissingIsZero(t *testing.T) {
	cats := []gradeCategory{{ID: 1, Weight: 100}}
	p := 600
	as := []gradeAssessment{{ID: 1, CategoryID: 1, MaxX10: 1000, Position: 1, Counts: true}, {ID: 2, CategoryID: 1, MaxX10: 1000, Position: 2, Counts: true}}
	if bp, _ := courseBp(cats, as, map[int64]gradeScore{1: {Points: &p}, 2: {Flag: "excused"}}); bp != 6000 {
		t.Errorf("excused: %d", bp)
	}
	if bp, _ := courseBp(cats, as, map[int64]gradeScore{1: {Points: &p}, 2: {Flag: "missing"}}); bp != 3000 {
		t.Errorf("missing: %d", bp)
	}
}

func TestBandsUseShownTenths(t *testing.T) {
	if m := markOf(defaultBands, shownTenths(8995)); m != "6" {
		t.Errorf("8995 gives %s", m)
	}
	if m := markOf(defaultBands, shownTenths(8994)); m != "5" {
		t.Errorf("8994 gives %s", m)
	}
	if m := markOf(defaultBands, shownTenths(0)); m != "1" {
		t.Errorf("0 gives %s", m)
	}
}
