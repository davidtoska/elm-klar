package main

import (
	"encoding/json"
	"time"
)

func validateNodes(nodes []Object) error {
	if len(nodes) < 2 || len(nodes) > 200 {
		return invalid("nodes", "Use 2–200 ordered nodes.")
	}
	seen := map[string]bool{}
	for _, n := range nodes {
		id := str(n, "id")
		if id == "" || seen[id] {
			return invalid("nodes", "Node IDs must be nonempty and unique.")
		}
		seen[id] = true
		if !contains([]string{"input", "ai", "review", "action", "decision", "wait", "output"}, str(n, "kind")) {
			return invalid("nodes", "Unknown node kind.")
		}
		if str(n, "kind") == "action" && !contains([]string{"record-evidence", "reserve", "place", "send", "match"}, str(n, "action")) {
			return invalid("nodes", "Supported bindings are record-evidence, reserve, place, send and match. Other actions require a manual step on the business record.")
		}
		if str(n, "kind") == "review" && !contains([]string{"sales", "commercial", "procurement", "warehouse", "planner", "quality", "finance", "manager"}, str(n, "role")) {
			return invalid("nodes", "A review node needs an eligible internal role.")
		}
		if _, exists := n["next"]; exists {
			return invalid("nodes", "Connections belong in the definition's edges, not in a node's next field.")
		}
		if num(n, "waitSeconds") < 0 || num(n, "waitSeconds") > 86400 {
			return invalid("nodes", "A wait must be between zero and 86400 seconds.")
		}
	}
	if str(nodes[0], "kind") != "input" || str(nodes[len(nodes)-1], "kind") != "output" {
		return invalid("nodes", "The first node must be input and the last output.")
	}
	return nil
}

func (o Operation) definition(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "edit":
		var nodes []Object
		if e := json.Unmarshal([]byte(f["nodes"]), &nodes); e != nil {
			return r, invalid("nodes", "Enter a JSON array of nodes.")
		}
		if len(nodes) > 200 {
			return r, invalid("nodes", "Maximum 200 nodes.")
		}
		r.Data["nodes"] = nodes
		var edges []Object
		if f["edges"] != "" && f["edges"] != "null" {
			if e := json.Unmarshal([]byte(f["edges"]), &edges); e != nil {
				return r, invalid("edges", "Invalid workflow connections.")
			}
		}
		if edges == nil {
			for i := 0; i+1 < len(nodes); i++ {
				edges = append(edges, Object{"from": str(nodes[i], "id"), "to": str(nodes[i+1], "id"), "label": "", "maxVisits": nil})
			}
		}
		r.Data["edges"] = edges
	case "publish":
		if e := validateNodes(objects(r.Data, "nodes")); e != nil {
			return r, e
		}
		if e := validateEdges(objects(r.Data, "nodes"), objects(r.Data, "edges")); e != nil {
			return r, e
		}
		r.Status = "published"
		r.Data["publishedBy"] = o.actor.ID
		r.Data["publicationEvidence"] = f["reason"]
	case "new-version":
		data := clone(r.Data)
		data["version"] = num(data, "version") + 1
		data["previous"] = r.ID
		return o.add("workflow-definitions", r.Title, "draft", r.ID, "", "", data)
	case "start":
		target, e := o.get(f["target"])
		if e != nil {
			return r, e
		}
		return o.add("workflow-runs", "Run · "+r.Title, "running", r.ID, "", "", Object{"definition": r.ID, "definitionRevision": r.Revision, "version": num(r.Data, "version"), "nodes": objects(r.Data, "nodes"), "edges": objects(r.Data, "edges"), "target": target.ID, "targetRevision": target.Revision, "index": 0, "attempt": 1, "steps": []Object{}, "visits": Object{}})
	}
	return r, o.save(&r)
}

func (o Operation) run(r Record) (Record, error) {
	switch o.command.Action {
	case "cancel":
		r.Status = "cancelled"
		r.Data["cancelReason"] = o.command.Fields["reason"]
	case "pause":
		r.Data["priorState"] = r.Status
		r.Status = "paused"
	case "resume":
		r.Status = str(r.Data, "priorState")
		if r.Status == "" {
			r.Status = "running"
		}
	case "advance":
		nodes := objects(r.Data, "nodes")
		index := int(num(r.Data, "index"))
		if index < 0 || index >= len(nodes) {
			return r, fail(409, "terminal", "This run has no active step.")
		}
		node := nodes[index]
		if str(node, "kind") == "review" && str(node, "role") != o.actor.Role {
			return r, fail(403, "reviewRole", "This step requires the published review role: "+str(node, "role"))
		}
		if str(node, "kind") == "wait" {
			deadline, e := time.Parse(time.RFC3339Nano, str(r.Data, "readyAt"))
			if e != nil || clock().Before(deadline) {
				return r, fail(409, "waiting", "This wait has not reached its server-owned deadline.")
			}
		}
		if str(node, "kind") == "action" && str(node, "action") != "record-evidence" {
			target, e := o.get(str(r.Data, "target"))
			if e != nil {
				return r, e
			}
			if int64(target.Revision) != num(r.Data, "targetRevision") {
				return r, conflictWith(o.actor, target, "The workflow's target changed after its input snapshot. Start a new reviewed run.")
			}
			var definition *Action
			for _, candidate := range actionCatalog(target.Kind) {
				if candidate.ID == str(node, "action") {
					copy := candidate
					definition = &copy
					break
				}
			}
			if definition == nil || !contains(definition.States, target.Status) {
				return r, fail(409, "actionPrecondition", "The published action is unavailable for the target's current state.")
			}
			if e = requireRole(o.actor, definition.Roles...); e != nil {
				return r, e
			}
			step := Operation{o.db, o.actor, Command{ID: o.command.ID + "/" + str(node, "id"), Action: str(node, "action"), Revision: target.Revision, Fields: o.command.Fields}, o.touched}
			target, e = step.change(target)
			if e != nil {
				return r, e
			}
			r.Data["targetRevision"] = target.Revision
		}
		next := index + 1
		edges := objects(r.Data, "edges")
		outgoing := []Object{}
		for _, edge := range edges {
			if str(edge, "from") == str(node, "id") {
				outgoing = append(outgoing, edge)
			}
		}
		if len(edges) > 0 && str(node, "kind") != "output" {
			if len(outgoing) == 0 {
				return r, fail(409, "deadEnd", "This definition has no outgoing connection for the active step.")
			}
			chosen := outgoing[0]
			if len(outgoing) > 1 {
				found := false
				for _, edge := range outgoing {
					if str(edge, "to") == o.command.Fields["branch"] {
						chosen = edge
						found = true
					}
				}
				if !found {
					return r, invalid("branch", "Select one of this step's published branches.")
				}
			}
			for i, n := range nodes {
				if str(n, "id") == str(chosen, "to") {
					next = i
					break
				}
			}
			if next <= index {
				key := str(node, "id") + "->" + str(chosen, "to")
				visits := Object{}
				if raw, ok := r.Data["visits"].(map[string]any); ok {
					visits = Object(raw)
				}
				if raw, ok := r.Data["visits"].(Object); ok {
					visits = raw
				}
				count := num(visits, key) + 1
				if count > num(chosen, "maxVisits") {
					return r, fail(409, "returnLimit", "The published clarification return limit has been reached.")
				}
				visits[key] = count
				r.Data["visits"] = visits
				r.Data["attempt"] = num(r.Data, "attempt") + 1
			}
		}
		steps := objects(r.Data, "steps")
		steps = append(steps, Object{"node": str(node, "id"), "kind": str(node, "kind"), "actor": o.actor.ID, "command": o.command.ID, "at": now(), "evidence": o.command.Fields["reason"], "attempt": num(r.Data, "attempt")})
		r.Data["steps"] = steps
		r.Data["index"] = next
		r.Status = "running"
		if str(node, "kind") == "output" || next == len(nodes) {
			r.Status = "succeeded"
		} else {
			switch str(nodes[next], "kind") {
			case "review", "input":
				r.Status = "awaiting input"
			case "wait":
				r.Status = "waiting"
				r.Data["readyAt"] = clock().Add(time.Duration(num(nodes[next], "waitSeconds")) * time.Second).UTC().Format(time.RFC3339Nano)
			}
		}
	}
	return r, o.save(&r)
}

func validateEdges(nodes, edges []Object) error {
	if len(edges) == 0 {
		return nil
	}
	positions := map[string]int{}
	for i, n := range nodes {
		positions[str(n, "id")] = i
	}
	out := map[string][]string{}
	seen := map[string]bool{}
	for _, edge := range edges {
		from, to := str(edge, "from"), str(edge, "to")
		fi, ok := positions[from]
		if !ok {
			return invalid("nodes", "A connection starts at an unknown node.")
		}
		ti, ok := positions[to]
		if !ok {
			return invalid("nodes", "A connection points to an unknown node.")
		}
		key := from + "->" + to
		if seen[key] {
			return invalid("nodes", "Duplicate connections are not allowed.")
		}
		seen[key] = true
		if fi >= ti && (num(edge, "maxVisits") < 1 || num(edge, "maxVisits") > 100) {
			return invalid("nodes", "Every backward connection needs a return limit from 1 to 100.")
		}
		out[from] = append(out[from], to)
	}
	var reaches func(string, string, map[string]bool) bool
	reaches = func(current, target string, visited map[string]bool) bool {
		if current == target {
			return true
		}
		if visited[current] {
			return false
		}
		visited[current] = true
		for _, next := range out[current] {
			if reaches(next, target, visited) {
				return true
			}
		}
		return false
	}
	for _, n := range nodes {
		id := str(n, "id")
		if !reaches(str(nodes[0], "id"), id, map[string]bool{}) || !reaches(id, str(nodes[len(nodes)-1], "id"), map[string]bool{}) {
			return invalid("nodes", "Every node must be reachable from input and have a path to the mandatory output.")
		}
	}
	return nil
}
