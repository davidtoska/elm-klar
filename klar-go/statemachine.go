package klar

import (
	"fmt"
	"strings"
)

// Transition is one legal status transition in a StateMachine.
type Transition struct {
	From       string `json:"from"`
	To         string `json:"to"`
	Action     string `json:"action"`
	Permission string `json:"permission,omitempty"`
}

// StateMachine enforces declarative status transitions, per-transition
// permissions, and consistent audit logging.
type StateMachine struct {
	name   string
	byFrom map[string][]Transition
	index  map[string]map[string]Transition
}

// NewStateMachine validates and builds a StateMachine from a list of legal
// transitions. Empty names, empty transition lists, missing From/To/Action, or
// duplicate (From, To) pairs return an error.
func NewStateMachine(name string, transitions []Transition) (*StateMachine, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		return nil, fmt.Errorf("klar: StateMachine name is empty")
	}
	if len(transitions) == 0 {
		return nil, fmt.Errorf("klar: StateMachine %q requires at least one transition", name)
	}
	sm := &StateMachine{
		name:   name,
		byFrom: make(map[string][]Transition),
		index:  make(map[string]map[string]Transition),
	}
	for i, tr := range transitions {
		if tr.From == "" || tr.To == "" || tr.Action == "" {
			return nil, fmt.Errorf("klar: StateMachine %q transition %d requires From, To and Action", name, i)
		}
		if sm.index[tr.From] == nil {
			sm.index[tr.From] = make(map[string]Transition)
		}
		if _, dup := sm.index[tr.From][tr.To]; dup {
			return nil, fmt.Errorf("klar: StateMachine %q has duplicate transition %s -> %s", name, tr.From, tr.To)
		}
		sm.index[tr.From][tr.To] = tr
		sm.byFrom[tr.From] = append(sm.byFrom[tr.From], tr)
	}
	return sm, nil
}

// Name returns the state machine's name.
func (sm *StateMachine) Name() string { return sm.name }

// Can reports whether transitioning from -> to is legal, returning the matching
// Transition when allowed.
func (sm *StateMachine) Can(from, to string) (Transition, bool) {
	targets, ok := sm.index[from]
	if !ok {
		return Transition{}, false
	}
	tr, ok := targets[to]
	return tr, ok
}

// AllowedFrom returns a copy of all legal transitions starting at from, in
// declaration order.
func (sm *StateMachine) AllowedFrom(from string) []Transition {
	list := sm.byFrom[from]
	if len(list) == 0 {
		return []Transition{}
	}
	out := make([]Transition, len(list))
	copy(out, list)
	return out
}

// Check verifies that transitioning from -> to is legal (409 illegalTransition
// with bilingual message if not) and that the caller holds tr.Permission when
// specified (403 forbidden via Ctx.Require).
func Check[U Account](sm *StateMachine, c *Ctx[U], from, to string) (Transition, error) {
	if sm == nil {
		return Transition{}, fmt.Errorf("klar: StateMachine is nil")
	}
	tr, ok := sm.Can(from, to)
	if !ok {
		return Transition{}, c.Fail(
			409,
			"illegalTransition",
			fmt.Sprintf("Cannot move %s from %s to %s.", sm.name, from, to),
			fmt.Sprintf("Kan ikke flytte %s fra %s til %s.", sm.name, from, to),
		)
	}
	if tr.Permission != "" {
		if err := c.Require(tr.Permission); err != nil {
			return Transition{}, err
		}
	}
	return tr, nil
}

// Apply checks the transition and permission, executes updateFn, and records an
// audit entry with the transition's Action and a status Change diff.
func Apply[U Account](sm *StateMachine, c *Ctx[U], entity string, id any, from, to, summary string, updateFn func() error) error {
	tr, err := Check(sm, c, from, to)
	if err != nil {
		return err
	}
	if updateFn != nil {
		if err := updateFn(); err != nil {
			return err
		}
	}
	if summary == "" {
		summary = fmt.Sprintf("%s -> %s", from, to)
	}
	return c.Audit(tr.Action, entity, id, summary, []Change{{
		Field: "status",
		From:  from,
		To:    to,
	}})
}
