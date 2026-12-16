package main

import "testing"

func up(n int64) *int64 { return &n }

// callTiers are the tiers of the eight vectors; PricingTest.elm holds the same table.
var callTiers = []priceTier{{up(1_000_000), 400}, {up(10_000_000), 250}, {nil, 100}}

var priceVectors = []struct {
	name     string
	metric   string
	included int64
	days     []int64
	tiers    []priceTier
	want     int64
}{
	{"under the included amount", "api_calls", 1_000_000, []int64{500_000, 300_000}, callTiers, 0},
	{"exactly the included amount", "api_calls", 1_000_000, []int64{600_000, 400_000}, callTiers, 0},
	{"1000 units into the first tier", "api_calls", 1_000_000, []int64{1_001_000}, callTiers, 40},
	{"exactly on the tier boundary", "api_calls", 1_000_000, []int64{2_000_000}, callTiers, 40_000},
	{"one unit past the boundary", "api_calls", 1_000_000, []int64{2_000_001}, callTiers, 40_000},
	{"into the third tier", "api_calls", 1_000_000, []int64{13_000_000}, callTiers, 285_000},
	{"half a minor unit rounds away from zero", "events_delivered", 0, []int64{600, 400}, []priceTier{{nil, 5}}, 1},
	{"storage is the peak day", "storage_gb", 100, []int64{90, 130, 110}, []priceTier{{nil, 20_000_000}}, 60_000},
}

func TestPriceUsageVectors(t *testing.T) {
	for _, v := range priceVectors {
		got, _ := priceUsage(v.included, quantityOf(v.metric, v.days), v.tiers)
		if got != v.want {
			t.Errorf("%s: %d, want %d", v.name, got, v.want)
		}
	}
	if _, lines := priceUsage(1_000_000, 13_000_000, callTiers); len(lines) != 3 || lines[1].Units != 9_000_000 {
		t.Errorf("lines: %+v", lines)
	}
	if roundMicro(-5000) != -1 || roundMicro(4999) != 0 {
		t.Errorf("rounding")
	}
}
