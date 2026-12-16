package main

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

// Key links: each KEY-n outside code and outside an existing link that names an issue the caller
// may see becomes [KEY-n](/issues/KEY-n). The raw text is what editors load.

var (
	codeSpan = regexp.MustCompile("(?s)```.*?```|`[^`\n]*`")
	keyOrMd  = regexp.MustCompile(`(\[[^\]]*\]\([^)]*\))|\b([A-Z]{2,5})-(\d+)\b`)
)

func linkKeys(c *Ctx, text string) string {
	if text == "" {
		return text
	}
	seen := map[string]bool{}
	visible := func(proj string, n int) bool {
		k := fmt.Sprintf("%s-%d", proj, n)
		if v, ok := seen[k]; ok {
			return v
		}
		w := &where{}
		w.add("p.key=? AND i.number=? AND i.deleted_at=''", proj, n)
		w.scopeIssues(c, "i")
		var one int
		err := c.DB.QueryRow(`SELECT 1 FROM issues i JOIN projects p ON p.id=i.project`+w.sql(), w.args...).Scan(&one)
		seen[k] = err == nil
		return err == nil
	}
	var out strings.Builder
	last := 0
	for _, m := range codeSpan.FindAllStringIndex(text, -1) {
		out.WriteString(linkPlain(text[last:m[0]], visible))
		out.WriteString(text[m[0]:m[1]])
		last = m[1]
	}
	out.WriteString(linkPlain(text[last:], visible))
	return out.String()
}

func linkPlain(s string, visible func(string, int) bool) string {
	return keyOrMd.ReplaceAllStringFunc(s, func(m string) string {
		if strings.HasPrefix(m, "[") {
			return m
		}
		i := strings.LastIndex(m, "-")
		n, _ := strconv.Atoi(m[i+1:])
		if !visible(m[:i], n) {
			return m
		}
		return "[" + m + "](/issues/" + m + ")"
	})
}
