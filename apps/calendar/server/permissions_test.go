package main

import (
	"strings"
	"testing"
)

// People read a refusal: it names what is missing in words, never by its code.
func TestRefusalNamesThePermissionInWords(t *testing.T) {
	for permission := range permissionRoles {
		names := permissionNames[permission]
		check(t, names[0] != "" && names[1] != "", permission+" has a name in both languages")
		for _, lang := range []string{"en", "nb"} {
			c := &Ctx{lang: lang, user: &principal{Role: "nobody"}}
			text := c.require(permission).Error()
			check(t, strings.Contains(text, permissionName(lang, permission)) && !strings.Contains(text, permission), lang+": "+text)
		}
	}
}
