package main

import (
	"database/sql"
	"sort"
	"strconv"
	"strings"
)

const (
	// maxBoardLanes is the most people with a lane of their own; the rest share the lane "others".
	maxBoardLanes = 12
	// laneCardCap is the most cards one column of one lane carries.
	laneCardCap = 20

	laneNone   = "none"
	laneOthers = "others"
)

type LaneColumn struct {
	Key   string      `json:"key"`
	Count int         `json:"count"`
	More  int         `json:"more"`
	Items []BoardCard `json:"items"`
}

// BoardLane is the part of the board one person has: the same columns, with that person's cards. The
// key is the person's id, "none" (nobody) or "others" (the people after the first maxBoardLanes).
type BoardLane struct {
	Key     string       `json:"key"`
	Name    string       `json:"name"`
	Count   int          `json:"count"`
	Columns []LaneColumn `json:"columns"`
}

// boardLanes divides the columns by assignee. wheres are the conditions of the columns, in their
// order, so every card of a column is in one lane and the counts of the lanes add up to the column's.
// The caller's own lane comes first, then the others by name, then "others" and "none".
func boardLanes(c *Ctx, cols []BoardColumn, wheres []*where, blocked map[int64]bool) ([]BoardLane, error) {
	counts := make([]map[int64]int, len(cols)) // per column: assignee (0 is nobody) to cards
	totals, names := map[int64]int{}, map[int64]string{}
	for i, w := range wheres {
		counts[i] = map[int64]int{}
		rows, err := c.DB.Query(`SELECT COALESCE(i.assignee,0),COALESCE((SELECT name FROM users WHERE id=i.assignee),''),count(*) FROM issues i`+w.sql()+` GROUP BY i.assignee`, w.args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var id int64
			var name string
			var n int
			if err = rows.Scan(&id, &name, &n); err != nil {
				rows.Close()
				return nil, err
			}
			counts[i][id], names[id] = n, name
			totals[id] += n
		}
		if err = rows.Close(); err != nil {
			return nil, err
		}
	}

	// The people with the most cards get a lane; the caller always does.
	var people []int64
	for id := range totals {
		if id != 0 {
			people = append(people, id)
		}
	}
	first := func(a, b int64) (bool, bool) { return a == c.User.ID, b == c.User.ID }
	sort.Slice(people, func(x, y int) bool {
		a, b := people[x], people[y]
		if mine, theirs := first(a, b); mine != theirs {
			return mine
		}
		if totals[a] != totals[b] {
			return totals[a] > totals[b]
		}
		return a < b
	})
	own := people[:min(len(people), maxBoardLanes)]
	sort.Slice(own, func(x, y int) bool {
		if mine, theirs := first(own[x], own[y]); mine != theirs {
			return mine
		}
		return names[own[x]] < names[own[y]]
	})
	lanes, at := []BoardLane{}, map[int64]int{}
	open := func(key, name string) int {
		lane := BoardLane{Key: key, Name: name}
		for _, col := range cols {
			lane.Columns = append(lane.Columns, LaneColumn{Key: col.Key, Items: []BoardCard{}})
		}
		lanes = append(lanes, lane)
		return len(lanes) - 1
	}
	for _, id := range own {
		at[id] = open(strconv.FormatInt(id, 10), names[id])
	}
	if len(people) > len(own) {
		others := open(laneOthers, "")
		for _, id := range people[len(own):] {
			at[id] = others
		}
	}
	if totals[0] > 0 {
		at[0] = open(laneNone, "")
	}

	// The lane of a card in SQL, to cut each lane of a column at its own cap.
	laneSQL := "0"
	var laneArgs []any
	if len(own) > 0 {
		var b strings.Builder
		b.WriteString("CASE WHEN i.assignee IS NULL THEN 0")
		for _, id := range own {
			b.WriteString(" WHEN i.assignee=? THEN ?")
			laneArgs = append(laneArgs, id, id)
		}
		laneSQL = b.String() + " ELSE -1 END"
	}
	for i, w := range wheres {
		for id, n := range counts[i] {
			lanes[at[id]].Columns[i].Count += n
			lanes[at[id]].Count += n
		}
		args := append(append(append([]any{}, laneArgs...), w.args...), laneCardCap)
		rows, err := c.DB.Query(`SELECT `+issueColumns+`,i.rank `+issueFrom+` WHERE i.id IN (SELECT id FROM (SELECT i.id AS id, row_number() OVER (PARTITION BY `+laneSQL+` ORDER BY i.rank, i.id) AS place FROM issues i`+w.sql()+`) WHERE place<=?) ORDER BY i.rank, i.id`, args...)
		if err != nil {
			return nil, err
		}
		if err = laneCards(rows, lanes, at, i, blocked); err != nil {
			return nil, err
		}
	}
	for l := range lanes {
		for i := range lanes[l].Columns {
			col := &lanes[l].Columns[i]
			col.More = col.Count - len(col.Items)
		}
	}
	return lanes, nil
}

func laneCards(rows *sql.Rows, lanes []BoardLane, at map[int64]int, column int, blocked map[int64]bool) error {
	defer rows.Close()
	for rows.Next() {
		var card BoardCard
		row, err := scanIssueWith(rows, &card.Rank)
		if err != nil {
			return err
		}
		card.IssueRow, card.Blocked = row, blocked[row.ID]
		var id int64
		if card.AssigneeID != nil {
			id = *card.AssigneeID
		}
		col := &lanes[at[id]].Columns[column]
		col.Items = append(col.Items, card)
	}
	return rows.Err()
}
