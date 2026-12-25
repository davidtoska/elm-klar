package main

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// The server writes codes and the client has their words (messages.go). These tests read both sources, so that a new
// audit action or order event without a name in src/Copy fails here and not on a person's screen.

func goSource(t *testing.T) string {
	t.Helper()
	files, err := filepath.Glob("*.go")
	if err != nil {
		t.Fatal(err)
	}
	var all strings.Builder
	for _, name := range files {
		if strings.HasSuffix(name, "_test.go") {
			continue
		}
		text, err := os.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		all.Write(text)
	}
	return all.String()
}

// elmFunction is the source of one top-level function.
func elmFunction(t *testing.T, file, name string) string {
	t.Helper()
	text, err := os.ReadFile(filepath.Join("..", "src", "Copy", file))
	if err != nil {
		t.Fatal(err)
	}
	_, rest, ok := strings.Cut(strings.ReplaceAll(string(text), "\r\n", "\n"), "\n"+name+" :")
	if !ok {
		t.Fatalf("%s has no %s", file, name)
	}
	body, _, _ := strings.Cut(rest, "\n\n\n")
	return body
}

func TestEveryAuditActionHasWords(t *testing.T) {
	source := goSource(t)
	verbs, entities := elmFunction(t, "Admin.elm", "verbName"), elmFunction(t, "Admin.elm", "entity")
	found := regexp.MustCompile(`(?:audit\(|INTO klar_audit[^\n]*\n?[^\n]*)["']([a-zA-Z]+)\.([a-zA-Z]+)["']`).FindAllStringSubmatch(source, -1)
	if len(found) < 60 {
		t.Fatalf("only %d actions found in the source", len(found))
	}
	for _, outcome := range []string{"delivered", "partial", "failed"} { // recordOutcome joins its action
		found = append(found, []string{"", "stop", outcome})
	}
	for _, m := range regexp.MustCompile(`moveOrder\(\w+, "\w+", "(\w+)"`).FindAllStringSubmatch(source, -1) {
		found = append(found, []string{"", "order", m[1]})
	}
	for _, m := range found {
		switch m[1] {
		case "auth", "preferences", "views", "pod": // whole sentences of their own in Copy.Admin.action
			continue
		}
		if !strings.Contains(verbs, `"`+m[2]+`" ->`) {
			t.Errorf("the audit action %s.%s has no words in Copy.Admin.verbName", m[1], m[2])
		}
		if !strings.Contains(entities, `"`+m[1]+`" ->`) {
			t.Errorf("the record %s of %s.%s has no words in Copy.Admin.entity", m[1], m[1], m[2])
		}
	}
}

func TestEveryOrderEventHasWords(t *testing.T) {
	source := goSource(t)
	names := elmFunction(t, "OrderPage.elm", "trackingKind")
	kinds := []string{"delivered", "failed", "codeRefused"} // the day roll and a wrong code write theirs without orderEvent
	for _, pattern := range []string{`orderEvent\([^\n]*?, "(\w+)",`, `moveOrder\(\w+, "\w+", "(\w+)"`, `\tev\("(\w+)"`} {
		found := regexp.MustCompile(pattern).FindAllStringSubmatch(source, -1)
		if len(found) == 0 {
			t.Fatalf("nothing in the source matches %s", pattern)
		}
		for _, m := range found {
			kinds = append(kinds, m[1])
		}
	}
	for _, kind := range kinds {
		if !strings.Contains(names, `"`+kind+`" ->`) {
			t.Errorf("the order event %s has no words in Copy.OrderPage.trackingKind", kind)
		}
	}
}
