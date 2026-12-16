package main

import "testing"

// The demo employee sits in Copenhagen (DK), the seed's own country and pattern: 17 May
// 2027 is Whit Monday there, so a week from it costs four days, and the holiday is named.
func TestDemoEmployeeFindsMay2027Holiday(t *testing.T) {
	_, r := setup(t)
	got := previewOf(r.employee, "vacation", "2027-05-17", "2027-05-21")
	if got.status != 200 || amountOf(got) != 400 {
		t.Fatalf("preview: %d %s", got.status, got.raw)
	}
	hols := got.body["holidays"].([]any)
	if len(hols) != 1 || hols[0].(map[string]any)["day"] != "2027-05-17" {
		t.Fatalf("holidays inside: %v", hols)
	}
}

// Holidays are computed from Easter, so every seeded year has them for every country.
func TestHolidaysOfAnyYear(t *testing.T) {
	for _, year := range []int{2025, 2027, 2030} {
		perCountry := map[string]int{}
		for _, h := range holidaysOf(year) {
			perCountry[h.country]++
		}
		for _, c := range []string{"NO", "SE", "GB", "DK"} {
			if perCountry[c] < 7 {
				t.Errorf("%d %s: %d holidays", year, c, perCountry[c])
			}
		}
	}
	s, r := setup(t)
	_ = s
	if h := r.hr.get("/api/holidays?country=DK&year=2029"); h.status != 200 || len(items(h)) < 9 {
		t.Fatalf("DK 2029: %d %s", h.status, h.raw)
	}
}
