package main

import (
	"database/sql"
	"encoding/json"
	"time"
)

// The rollouts area of the seed (E4, anchor: flags): 36 rollouts, 24 running across the five stages, 4
// paused of which one by the guard, 8 ended. The small seed keeps the same mix with 12. The flags
// themselves are not changed: the board is what the seed adds.
func seedRollouts(store *Store, today time.Time, size seedSize) error {
	empty, err := isEmpty(store.db, "rollouts")
	if err != nil || !empty {
		return err
	}
	running, paused, completed, rolledBack := 24, 4, 5, 3
	if size.name == "small" {
		running, paused, completed, rolledBack = 6, 2, 1, 1
	}
	return inTx(store, func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT id FROM flags WHERE audience='internal' AND archived_at IS NULL AND key<>'new-export-pipeline' ORDER BY id`)
		if err != nil {
			return err
		}
		var flags []int64
		for rows.Next() {
			var id int64
			if err := rows.Scan(&id); err != nil {
				_ = rows.Close()
				return err
			}
			flags = append(flags, id)
		}
		_ = rows.Close()
		if len(flags) == 0 {
			return nil
		}
		rng := areaRand(44)
		type slot struct {
			flag int64
			env  string
		}
		var slots []slot
		for _, id := range flags {
			slots = append(slots, slot{id, "staging"}, slot{id, "production"})
		}
		stages, _ := json.Marshal(defaultStages)
		insert := func(s slot, status string, stage int, startedAgo time.Duration, guard bool, soak int) error {
			started := today.Add(-startedAgo)
			created := started.Add(-time.Duration(max(stage, 0)+1) * 36 * time.Hour)
			var ended any
			if status == "completed" || status == "rolledBack" {
				ended = stamp(started)
			}
			_, err := tx.Exec(`INSERT INTO rollouts(flag_id,env,variation,stages,stage,stage_started_at,min_soak_hours,status,paused_by_guard,created_at,ended_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
				s.flag, s.env, "on", string(stages), stage, stamp(started), soak, status, boolInt(guard), stamp(created), ended)
			return err
		}
		n := 0
		next := func() slot { s := slots[n%len(slots)]; n++; return s }
		for i := 0; i < running+paused && n < len(slots); i++ {
			s := next()
			stage := i % len(defaultStages)
			ago := time.Duration(2+rng.IntN(70)) * time.Hour
			soak := []int{24, 24, 48, 12}[rng.IntN(4)]
			if i < running {
				if err := insert(s, "running", stage, ago, false, soak); err != nil {
					return err
				}
				continue
			}
			if err := insert(s, "paused", stage, ago, i == running, soak); err != nil {
				return err
			}
		}
		for i := 0; i < completed+rolledBack; i++ {
			s := slots[(i*2)%len(slots)]
			ago := time.Duration(3+rng.IntN(40)) * 24 * time.Hour
			if i < completed {
				if err := insert(s, "completed", len(defaultStages)-1, ago, false, 24); err != nil {
					return err
				}
				continue
			}
			if err := insert(s, "rolledBack", rng.IntN(3), ago, false, 24); err != nil {
				return err
			}
		}
		return nil
	})
}
