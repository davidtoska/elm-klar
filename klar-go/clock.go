package klar

import (
	"sync"
	"time"
)

// Clock is a thread-safe virtual clock for tests and simulations. Its Now method plugs
// directly into Config.Now.
type Clock struct {
	mu  sync.RWMutex
	now time.Time
}

// NewClock returns a virtual clock starting at start (or time.Now().UTC() when start is
// zero).
func NewClock(start time.Time) *Clock {
	if start.IsZero() {
		start = time.Now().UTC()
	}
	return &Clock{now: start}
}

// Now returns the current virtual time.
func (c *Clock) Now() time.Time {
	c.mu.RLock()
	t := c.now
	c.mu.RUnlock()
	return t
}

// Advance moves the virtual clock forward (or backward) by d.
func (c *Clock) Advance(d time.Duration) {
	c.mu.Lock()
	c.now = c.now.Add(d)
	c.mu.Unlock()
}

// Set replaces the virtual clock's current time with t.
func (c *Clock) Set(t time.Time) {
	c.mu.Lock()
	c.now = t
	c.mu.Unlock()
}
