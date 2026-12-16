package main

import "os"

// waitForApproval puts a seeded closed month back to "waiting for approval" (the seed has no
// closing period: that status is made by the close flow, S21).
func (h *harness) waitForApproval(label string) {
	h.t.Helper()
	if _, err := h.store.db.Exec(`UPDATE periods SET status='closing',requested_by=(SELECT id FROM users WHERE role='accountant' ORDER BY id LIMIT 1),requested_at='2026-12-01T08:00:00Z',closed_by=NULL,closed_at=NULL,note='All bank lines matched.' WHERE label=?`, label); err != nil {
		h.t.Fatal(err)
	}
}

func osStat(path string) (int64, error) {
	st, err := os.Stat(path)
	if err != nil {
		return 0, err
	}
	return st.Size(), nil
}
