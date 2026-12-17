package main

// changeDetail is the detail of an audit row of an edit: the request and, under "changes", each
// field that changed with its old and new value (the audit drawer draws them as a diff). A list
// entry whose two values are equal is left out.
func changeDetail(c *Ctx, list [][3]string) map[string]any {
	changes := map[string]any{}
	for _, ch := range list {
		if ch[1] != ch[2] {
			changes[ch[0]] = map[string]string{"from": ch[1], "to": ch[2]}
		}
	}
	return map[string]any{"method": c.R.Method, "path": c.R.URL.Path, "changes": changes}
}
