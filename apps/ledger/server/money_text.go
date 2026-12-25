package main

import (
	"regexp"
	"strconv"
	"strings"
)

// nbsp keeps the currency and the amount on one line, as Klar.Money writes them.
const nbsp = "\u00a0"

// moneyText is an amount inside a message to a person, as the client writes money in English:
// "NOK 16,312.50". norwegian turns it into "16 312,50 NOK". The audit log and the files keep
// the plain form of minor.
func moneyText(n int64, currency string) string {
	sign := ""
	if n < 0 {
		sign, n = "\u2212", -n
	}
	whole := strconv.FormatInt(n/100, 10)
	for i := len(whole) - 3; i > 0; i -= 3 {
		whole = whole[:i] + "," + whole[i:]
	}
	cents := strconv.FormatInt(100+n%100, 10)[1:]
	return sign + currency + nbsp + whole + "." + cents
}

var moneyInText = regexp.MustCompile(`([A-Z]{3})\x{00a0}(\d{1,3}(?:,\d{3})*)\.(\d{2})`)

// norwegianMoney rewrites every amount moneyText put into a message.
func norwegianMoney(text string) string {
	return moneyInText.ReplaceAllStringFunc(text, func(found string) string {
		m := moneyInText.FindStringSubmatch(found)
		return strings.ReplaceAll(m[2], ",", nbsp) + "," + m[3] + nbsp + m[1]
	})
}
