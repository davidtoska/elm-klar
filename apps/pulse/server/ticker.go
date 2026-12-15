package main

import (
	"context"
	"log"
	"time"
)

// runTicker is the one goroutine of the simulated platform: every interval one step in one
// transaction, until the context ends. With a virtual clock each tick first moves the clock 60 s.
func (s *Server) runTicker(ctx context.Context, interval time.Duration) {
	t := time.NewTicker(interval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			if err := s.tick(); err != nil {
				log.Printf("pulse: simulation step: %v", err)
			}
		}
	}
}

func (s *Server) tick() error {
	s.stepMu.Lock()
	defer s.stepMu.Unlock()
	if s.clk != nil && s.clk.mode == "virtual" {
		s.clk.advance(time.Minute)
	}
	tx, err := s.store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err = simulateStep(tx, s.now(), s.rng); err != nil {
		return err
	}
	return tx.Commit()
}
