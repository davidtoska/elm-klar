package main

// maxMemberCapacity is the most points one person can be given in a sprint.
const maxMemberCapacity = 200

type capacityInput struct {
	Members []struct {
		User   int64 `json:"user"`
		Points int   `json:"points"`
	} `json:"members"`
}

// putCapacity sets the points each named person has in a planned or active sprint. A person who is
// not a member of the sprint's project, or points outside 0-200, are a 422 and nothing is written.
// The sprint's own capacity becomes the sum of its rows.
func (s *Server) putCapacity(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in capacityInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := sprintByID(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = requireProject(c, "sprint.manage", cur.ProjectID); err != nil {
		return nil, err
	}
	if err = requireWritable(c, cur.ProjectID); err != nil {
		return nil, err
	}
	if cur.State == "closed" {
		return nil, c.Fail(409, "sprintClosed", "A closed sprint cannot be changed.", "En avsluttet sprint kan ikke endres.")
	}
	if len(in.Members) == 0 {
		return nil, c.Invalid("members", "Send at least one person.", "Send minst én person.")
	}
	for _, m := range in.Members {
		if m.Points < 0 || m.Points > maxMemberCapacity {
			return nil, c.Invalid("points", "Enter whole points from 0 to 200.", "Skriv inn hele poeng fra 0 til 200.")
		}
		var n int
		if err = c.DB.QueryRow(`SELECT count(*) FROM project_members WHERE project=? AND user=?`, cur.ProjectID, m.User).Scan(&n); err != nil {
			return nil, err
		}
		if n == 0 {
			return nil, c.Invalid("user", "Only a member of the project can have capacity.", "Bare et medlem av prosjektet kan ha kapasitet.")
		}
	}
	same := true
	for _, m := range in.Members {
		var n int
		if err = c.DB.QueryRow(`SELECT count(*) FROM sprint_capacity WHERE sprint=? AND user=? AND points=?`, id, m.User, m.Points).Scan(&n); err != nil {
			return nil, err
		}
		same = same && n == 1
	}
	if same {
		r, err := buildReport(c, id)
		return asItIs(c, r, err)
	}
	for _, m := range in.Members {
		if _, err = c.DB.Exec(`INSERT INTO sprint_capacity(sprint,user,points) VALUES(?,?,?) ON CONFLICT(sprint,user) DO UPDATE SET points=excluded.points`, id, m.User, m.Points); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE sprints SET capacity=(SELECT COALESCE(sum(points),0) FROM sprint_capacity WHERE sprint=?),version=version+1 WHERE id=?`, id, id); err != nil {
		return nil, err
	}
	if err = c.Audit("update", "sprint", id, "Set capacity of sprint "+cur.Name, request(c)); err != nil {
		return nil, err
	}
	return buildReport(c, id)
}
