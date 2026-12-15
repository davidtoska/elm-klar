package main

import (
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

// Every message the server writes has a Norwegian text (COMMON 1.13): each string literal
// given to fail() as the message and to fieldErrors.add() as the text is found in
// nbMessages, and each message built from a value matches one of nbPatterns.
func TestEveryMessageHasNorwegian(t *testing.T) {
	files, err := filepath.Glob("*.go")
	if err != nil {
		t.Fatal(err)
	}
	set := token.NewFileSet()
	checked := 0
	for _, name := range files {
		if strings.HasSuffix(name, "_test.go") {
			continue
		}
		source, err := os.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		file, err := parser.ParseFile(set, name, source, 0)
		if err != nil {
			t.Fatal(err)
		}
		ast.Inspect(file, func(n ast.Node) bool {
			call, ok := n.(*ast.CallExpr)
			if !ok {
				return true
			}
			var text ast.Expr
			switch fun := call.Fun.(type) {
			case *ast.Ident:
				if fun.Name == "fail" && len(call.Args) == 3 {
					text = call.Args[2]
				}
			case *ast.SelectorExpr:
				if fun.Sel.Name == "add" && len(call.Args) == 2 {
					text = call.Args[1]
				}
			}
			if lit, ok := text.(*ast.BasicLit); ok && lit.Kind == token.STRING {
				en, _ := strconv.Unquote(lit.Value)
				checked++
				if norwegian(en) == en {
					t.Errorf("%s: no Norwegian text for %q", set.Position(lit.Pos()), en)
				}
			}
			return true
		})
	}
	if checked < 50 {
		t.Fatalf("only %d messages found; the scan is broken", checked)
	}
	for _, en := range []string{
		"The kind must match the parent account (asset).",
		"The invoice currency (EUR) differs from the bank transaction (NOK).",
		"The payment exceeds the outstanding 1 250.00 NOK.",
		"The chart of accounts lacks account 1920.",
		"Send the request as application/json.",
		"Send the request as multipart/form-data.",
	} {
		if norwegian(en) == en {
			t.Errorf("no Norwegian text for %q", en)
		}
	}
}
