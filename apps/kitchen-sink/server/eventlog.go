package main

import (
	"fmt"
	"strings"
	"time"
)

// The event log is a virtual table of one million events. The rows are not stored:
// event n (0 based) is made by a formula, so the table costs no SQLite space and no
// start-up time, and every answer is the same across runs. Kind, level and warehouse
// repeat with periods 5, 3 and 7, so whether an event matches a rule or a search
// depends only on n mod 105. The server checks the 105 places of that cycle, counts
// the matches arithmetically and computes the k-th match directly: a block at any
// offset costs O(105 + limit), whatever the filter. The time grows with n, so the
// sequence and the time sort the same way.

const eventCount = 1000000
const eventCycle = 105

var eventKinds = []string{"created", "paid", "packed", "shipped", "returned"}
var eventLevels = []string{"info", "warning", "error"}
var eventWarehouses = []string{"Oslo", "Bergen", "Trondheim", "Stavanger", "Tromsø", "Kristiansand", "Bodø"}
var eventEpoch = time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC).UnixMilli()

type eventRow struct {
	ID        string `json:"id"`
	Seq       int    `json:"seq"`
	Kind      string `json:"kind"`
	Level     string `json:"level"`
	Warehouse string `json:"warehouse"`
	At        int64  `json:"at"`
}

func eventAt(n int) eventRow {
	return eventRow{
		ID:        fmt.Sprintf("EV-%07d", n+1),
		Seq:       n + 1,
		Kind:      eventKinds[n%len(eventKinds)],
		Level:     eventLevels[n%len(eventLevels)],
		Warehouse: eventWarehouses[n%len(eventWarehouses)],
		At:        eventEpoch + int64(n)*37000,
	}
}

// matchesEvent applies the rule of the filter bar to an event. Only the text fields
// of the cycle can be filtered, so the answer is the same for every event in one
// place of the cycle.
func (c condition) matchesEvent(row eventRow) (bool, error) {
	if c.Field == "" {
		result := c.Combinator != "any"
		for _, child := range c.Children {
			match, err := child.matchesEvent(row)
			if err != nil {
				return false, err
			}
			if c.Combinator == "any" {
				result = result || match
			} else {
				result = result && match
			}
		}
		if c.Negated {
			result = !result
		}
		return result, nil
	}
	var text string
	switch c.Field {
	case "kind":
		text = row.Kind
	case "level":
		text = row.Level
	case "warehouse":
		text = row.Warehouse
	default:
		return false, fmt.Errorf("unsupported field %s", c.Field)
	}
	text = strings.ToLower(text)
	value := ""
	if len(c.Values) > 0 {
		value = strings.ToLower(c.Values[0])
	}
	inValues := false
	for _, v := range c.Values {
		if strings.ToLower(v) == text {
			inValues = true
		}
	}
	switch c.Operator {
	case "is":
		return text == value, nil
	case "isNot":
		return text != value, nil
	case "anyOf":
		return inValues, nil
	case "noneOf":
		return !inValues, nil
	case "contains":
		return strings.Contains(text, value), nil
	case "notContains":
		return !strings.Contains(text, value), nil
	case "starts":
		return strings.HasPrefix(text, value), nil
	case "ends":
		return strings.HasSuffix(text, value), nil
	case "empty":
		return text == "", nil
	case "notEmpty":
		return text != "", nil
	}
	return false, fmt.Errorf("unsupported operator %s", c.Operator)
}

type eventQuery struct {
	Search string `json:"search"`
	Offset int    `json:"offset"`
	Limit  int    `json:"limit"`
	Sort   []struct {
		Field      string `json:"field"`
		Descending bool   `json:"descending"`
	} `json:"sort"`
	Rule condition `json:"rule"`
}

// eventBlock answers one block of the event log: the matching events from offset,
// at most limit of them, and how many match in all.
func eventBlock(q eventQuery) ([]eventRow, int, error) {
	descending := false
	for i, s := range q.Sort {
		if s.Field != "seq" && s.Field != "at" {
			return nil, 0, fmt.Errorf("unsupported sort field %s", s.Field)
		}
		if i == 0 {
			descending = s.Descending
		}
	}
	needle := strings.ToLower(strings.TrimSpace(q.Search))
	places := []int{}
	for r := 0; r < eventCycle; r++ {
		row := eventAt(r)
		match, err := q.Rule.matchesEvent(row)
		if err != nil {
			return nil, 0, err
		}
		if match && strings.Contains(strings.ToLower(row.Kind+" "+row.Level+" "+row.Warehouse), needle) {
			places = append(places, r)
		}
	}
	total := 0
	for _, r := range places {
		if r < eventCount {
			total += (eventCount-1-r)/eventCycle + 1
		}
	}
	rows := []eventRow{}
	for k := q.Offset; k < total && k < q.Offset+q.Limit; k++ {
		index := k
		if descending {
			index = total - 1 - k
		}
		n := (index/len(places))*eventCycle + places[index%len(places)]
		rows = append(rows, eventAt(n))
	}
	return rows, total, nil
}

func queryEvents(c *ctx) (any, error) {
	var q eventQuery
	if err := c.Decode(&q); err != nil {
		return nil, err
	}
	if q.Offset < 0 {
		q.Offset = 0
	}
	if q.Limit < 1 {
		q.Limit = 100
	}
	if q.Limit > 500 {
		q.Limit = 500
	}
	if strings.TrimSpace(q.Search) == "fail" {
		return nil, c.Fail(503, "unavailable", "Intentional event log failure", "Tilsiktet feil i hendelsesloggen")
	}
	rows, total, err := eventBlock(q)
	if err != nil {
		return nil, c.Fail(400, "badRequest", err.Error(), err.Error())
	}
	return struct {
		Rows  []eventRow `json:"rows"`
		Total int        `json:"total"`
	}{rows, total}, nil
}
