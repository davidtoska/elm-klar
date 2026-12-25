package main

import (
	"encoding/json"
	"strings"
	"time"
)

func validateNodes(nodes []Object) error {
	if len(nodes) < 2 || len(nodes) > 200 {
		return invalid("nodes", say("Use 2–200 ordered nodes.", "Bruk 2–200 trinn i rekkefølge."))
	}
	seen := map[string]bool{}
	for _, n := range nodes {
		id := str(n, "id")
		if id == "" || seen[id] {
			return invalid("nodes", say("Node IDs must be nonempty and unique.", "Id-ene til trinnene må være unike og ikke tomme."))
		}
		seen[id] = true
		if !contains([]string{"input", "ai", "review", "action", "decision", "wait", "output"}, str(n, "kind")) {
			return invalid("nodes", say("Unknown node kind.", "Ukjent type trinn."))
		}
		if str(n, "kind") == "action" && !contains([]string{"record-evidence", "reserve", "place", "send", "match"}, str(n, "action")) {
			return invalid("nodes", say("Supported bindings are record-evidence, reserve, place, send and match. Other actions require a manual step on the business record.", "Handlingene som støttes, er record-evidence, reserve, place, send og match. Andre handlinger krever et trinn som gjøres for hånd på posten."))
		}
		if str(n, "kind") == "review" && !contains([]string{"sales", "commercial", "procurement", "warehouse", "planner", "quality", "finance", "manager"}, str(n, "role")) {
			return invalid("nodes", say("A review node needs an eligible internal role.", "Et kontrolltrinn trenger en intern rolle som kan kontrollere."))
		}
		if state := str(n, "state"); state != "" && json.Unmarshal([]byte(state), &Object{}) != nil {
			return invalid("nodes", sayf("The initial state of %q must be a JSON object.", "Starttilstanden til %q må være et JSON-objekt.", str(n, "label")))
		}
		if _, exists := n["next"]; exists {
			return invalid("nodes", say("Connections belong in the definition's edges, not in a node's next field.", "Forbindelser hører hjemme i definisjonens edges, ikke i et trinns next-felt."))
		}
		if num(n, "waitSeconds") < 0 || num(n, "waitSeconds") > 86400 {
			return invalid("nodes", say("A wait must be between zero and 86400 seconds.", "En ventetid må være mellom null og 86400 sekunder."))
		}
	}
	if str(nodes[0], "kind") != "input" || str(nodes[len(nodes)-1], "kind") != "output" {
		return invalid("nodes", say("The first node must be input and the last output.", "Det første trinnet må være input og det siste output."))
	}
	return nil
}

func (o Operation) definition(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "edit":
		var nodes []Object
		if e := json.Unmarshal([]byte(f["nodes"]), &nodes); e != nil {
			return r, invalid("nodes", say("Enter a JSON array of nodes.", "Skriv en JSON-liste med trinn."))
		}
		if len(nodes) > 200 {
			return r, invalid("nodes", say("Maximum 200 nodes.", "Høyst 200 trinn."))
		}
		r.Data["nodes"] = nodes
		var edges []Object
		if f["edges"] != "" && f["edges"] != "null" {
			if e := json.Unmarshal([]byte(f["edges"]), &edges); e != nil {
				return r, invalid("edges", say("Invalid workflow connections.", "Ugyldige forbindelser i prosessen."))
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
		return o.add("workflow-runs", joined(titleRun, r.Title), "running", r.ID, "", "", Object{"definition": r.ID, "definitionRevision": r.Revision, "version": num(r.Data, "version"), "nodes": objects(r.Data, "nodes"), "edges": objects(r.Data, "edges"), "target": target.ID, "targetRevision": target.Revision, "index": 0, "attempt": 1, "steps": []Object{}, "visits": Object{}})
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
			return r, fail(409, "terminal", say("This run has no active step.", "Kjøringen har ikke noe aktivt trinn."))
		}
		node := nodes[index]
		if str(node, "kind") == "review" && str(node, "role") != o.actor.Role {
			return r, fail(403, "reviewRole", say("This step requires the published review role: ", "Trinnet krever den publiserte kontrollrollen ")+codeName(str(node, "role")))
		}
		if str(node, "kind") == "wait" {
			deadline, e := time.Parse(time.RFC3339Nano, str(r.Data, "readyAt"))
			if e != nil || clock().Before(deadline) {
				return r, fail(409, "waiting", say("This wait has not reached its server-owned deadline.", "Ventetiden er ikke ute ennå."))
			}
		}
		if str(node, "kind") == "action" && str(node, "action") != "record-evidence" {
			target, e := o.get(str(r.Data, "target"))
			if e != nil {
				return r, e
			}
			if int64(target.Revision) != num(r.Data, "targetRevision") {
				return r, conflictWith(o.actor, target, say("The workflow's target changed after its input snapshot. Start a new reviewed run.", "Posten er endret etter at kjøringen startet. Start en ny kjøring."))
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
				return r, fail(409, "actionPrecondition", say("The published action is unavailable for the target's current state.", "Den publiserte handlingen er ikke mulig med statusen posten har nå."))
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
				return r, fail(409, "deadEnd", say("This definition has no outgoing connection for the active step.", "Definisjonen har ingen forbindelse ut av det aktive trinnet."))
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
					return r, invalid("branch", say("Select one of this step's published branches.", "Velg en av trinnets publiserte grener."))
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
					return r, fail(409, "returnLimit", say("The published clarification return limit has been reached.", "Grensen for hvor mange ganger trinnet kan gå tilbake, er nådd."))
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
	for _, n := range nodes {
		if str(n, "kind") != "decision" {
			continue
		}
		labels := map[string]bool{}
		for _, edge := range edges {
			if label := strings.TrimSpace(str(edge, "label")); str(edge, "from") == str(n, "id") && label != "" {
				labels[label] = true
			}
		}
		if len(labels) < 2 {
			return invalid("nodes", sayf("The decision %q needs at least two ways on, each with its own name.", "Valget %q trenger minst to veier videre, hver med sitt eget navn.", str(n, "label")))
		}
	}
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
			return invalid("nodes", say("A connection starts at an unknown node.", "En forbindelse starter i et ukjent trinn."))
		}
		ti, ok := positions[to]
		if !ok {
			return invalid("nodes", say("A connection points to an unknown node.", "En forbindelse peker på et ukjent trinn."))
		}
		key := from + "->" + to
		if seen[key] {
			return invalid("nodes", say("Duplicate connections are not allowed.", "Samme forbindelse kan ikke stå to ganger."))
		}
		seen[key] = true
		if fi >= ti && (num(edge, "maxVisits") < 1 || num(edge, "maxVisits") > 100) {
			return invalid("nodes", say("Every backward connection needs a return limit from 1 to 100.", "Hver forbindelse bakover må ha en grense fra 1 til 100."))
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
			return invalid("nodes", say("Every node must be reachable from input and have a path to the mandatory output.", "Hvert trinn må kunne nås fra input og ha en vei til output."))
		}
	}
	return nil
}
