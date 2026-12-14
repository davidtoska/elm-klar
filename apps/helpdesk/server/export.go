package main

import "strings"

// csvCell guards a cell against spreadsheet formulas (COMMON 1.18): a cell that starts
// with =, +, - or @, or a tab or carriage return, gets a leading apostrophe. The CSV
// routes arrive in a later slice; the guard is here so they all use the same one.
func csvCell(v string) string {
	if strings.HasPrefix(v, "\t") || strings.HasPrefix(v, "\r") || strings.ContainsRune("=+-@", firstRune(v)) {
		return "'" + v
	}
	return v
}

func firstRune(v string) rune {
	for _, r := range v {
		return r
	}
	return 0
}
