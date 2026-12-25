package main

// Two languages (COMMON 1.13). Every message a person can read is written in English and
// Norwegian (Bokmål) where it is made, side by side, so one cannot be forgotten. Codes
// (status, role, kind, audit action) are never translated here: the client does that.

const (
	langEN = "en"
	langNB = "nb"
)

func pick(lang, en, nb string) string {
	if lang == langNB && nb != "" {
		return nb
	}
	return en
}
