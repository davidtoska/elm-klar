package main

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"
	"time"
)

// TestScopeRefusesUnknownNames (pulse-g1-1): "is not Payments", the name in place of the key, excluded nothing and was
// saved. A silence for the team but not the service then kept its alerts quiet too.
func TestScopeRefusesUnknownNames(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	silence := func(name, scope string) map[string]any {
		return map[string]any{"name": name, "scope": json.RawMessage(scope), "reason": "", "onStatusPage": false,
			"startsAt": testNow.UnixMilli(), "endsAt": testNow.Add(time.Hour).UnixMilli()}
	}
	team := condJSON("team", "is", "payments")
	refused := map[string]string{
		ruleJSON("all", team, condJSON("service", "isNot", "Payments")):                                 `There is no service with the key "Payments".`,
		ruleJSON("all", condJSON("service", "is", "Payments")):                                          `There is no service with the key "Payments".`,
		ruleJSON("all", team, condJSON("service", "noneOf", "payments", "PAYMENTS")):                    `There is no service with the key "PAYMENTS".`,
		ruleJSON("all", team, json.RawMessage(ruleJSON("any", condJSON("service", "isNot", "ledger")))): `There is no service with the key "ledger".`,
		ruleJSON("all", condJSON("team", "isNot", "Payments")):                                          `There is no team with the key "Payments".`,
		ruleJSON("all", condJSON("tag", "isNot", "PCI")):                                                `No service has the tag "PCI".`,
	}
	for scope, sentence := range refused {
		w := x.send("engineer", "POST", "/api/silences", silence("Refused", scope))
		expect(t, w, 422)
		if got := asMap(t, w)["fields"].(map[string]any)["scope"]; got != sentence {
			t.Errorf("silence %s: %v", scope, got)
		}
		w = x.send("admin", "POST", "/api/alert-rules", ruleBody("Refused", scope, errorRateAbove("5"), nil))
		expect(t, w, 422)
		if got := asMap(t, w)["fields"].(map[string]any)["scope"]; got != sentence {
			t.Errorf("rule %s: %v", scope, got)
		}
	}
	w := x.send("engineer", "POST", "/api/silences", silence("All but Payments", ruleJSON("all", team, condJSON("service", "isNot", "payments"))))
	expect(t, w, 201)
	// an archived service is still one a scope may leave out: a rule that names it can be saved again
	expect(t, x.send("admin", "DELETE", "/api/services/image-proxy", nil), 204)
	expect(t, x.send("engineer", "POST", "/api/silences", silence("Not the archived one", ruleJSON("all", team, condJSON("service", "isNot", "image-proxy")))), 201)
}

// TestSessionNamesWhatAScopeChoosesFrom: the live services by key and name, and the tags they have.
func TestSessionNamesWhatAScopeChoosesFrom(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	read := func() (services map[string]string, tags []string) {
		var got struct {
			Services []serviceRef `json:"services"`
			Tags     []string     `json:"tags"`
		}
		w := x.get("viewer", "/api/session")
		expect(t, w, 200)
		if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		services = map[string]string{}
		for _, s := range got.Services {
			services[s.Key] = s.Name
		}
		return services, got.Tags
	}
	services, tags := read()
	if len(services) != 15 || services["payments"] != "Payments" || !slices.Contains(tags, "pci") || !slices.IsSorted(tags) {
		t.Fatalf("services %v, tags %s", services, strings.Join(tags, " "))
	}
	expect(t, x.send("admin", "DELETE", "/api/services/image-proxy", nil), 204)
	if services, _ = read(); len(services) != 14 || services["image-proxy"] != "" {
		t.Fatalf("an archived service is offered: %v", services)
	}
}
