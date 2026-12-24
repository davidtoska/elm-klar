package main

import (
	"fmt"
	"os"
	"regexp"
	"strings"
	"testing"
)

// The client shows audit actions, entities and permissions in words from src/Copy/Names.elm
// (S42). A code that is new on the server and missing there would be shown as it is.
func TestClientNamesEveryCode(t *testing.T) {
	t.Parallel()
	source, err := os.ReadFile("../src/Copy/Names.elm")
	if err != nil {
		t.Fatal(err)
	}
	named := func(what, code string) {
		if !strings.Contains(string(source), fmt.Sprintf("( %q, {", code)) {
			t.Errorf("%s %q has no name in src/Copy/Names.elm", what, code)
		}
	}
	for permission := range permissions {
		named("permission", permission)
	}
	files, err := os.ReadDir(".")
	if err != nil {
		t.Fatal(err)
	}
	// Every action literal handed to an audit call or written to klar_audit.
	action := regexp.MustCompile(`(?i)audit\w*\([^"\n]*"([a-z]+\.[a-zA-Z]+)"`)
	found := 0
	for _, file := range files {
		if !strings.HasSuffix(file.Name(), ".go") || strings.HasSuffix(file.Name(), "_test.go") {
			continue
		}
		text, err := os.ReadFile(file.Name())
		if err != nil {
			t.Fatal(err)
		}
		for _, match := range action.FindAllStringSubmatch(string(text), -1) {
			found++
			named("audit action", match[1])
		}
	}
	if found < 40 {
		t.Fatalf("the test read only %d audit calls; the pattern no longer fits the code", found)
	}
	// What the seed and a run of the server wrote.
	e := newEnv(t)
	rows, err := e.store.db.Query(`SELECT DISTINCT action, entity FROM klar_audit`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var a, entity string
		if err := rows.Scan(&a, &entity); err != nil {
			t.Fatal(err)
		}
		named("audit action", a)
		if entity != "" && !strings.HasPrefix(a, "auth.") {
			named("audit entity", entity)
		}
	}
}
