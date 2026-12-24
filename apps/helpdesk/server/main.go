package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net"
	"os"
	"os/signal"
	"syscall"
	"time"
	_ "time/tzdata"

	clientpublic "klar-helpdesk/public"
)

// config is what the flags say.
type config struct {
	host, db, public string
	port             int
	demo, simulate   bool
	seedSize         string
	interval         time.Duration
	clock            time.Time // zero: the real clock
	// createAdmin is the address of the first administrator; the program makes it and ends.
	createAdmin, adminName string
}

// parseFlags reads the command line. --clock is honoured only with --demo: a real desk
// must never run on a false clock, so without --demo (or with a value that is not
// RFC 3339) it is an error with one line that says why.
func parseFlags(args []string, out io.Writer) (config, error) {
	var cfg config
	fs := flag.NewFlagSet("helpdesk", flag.ContinueOnError)
	fs.SetOutput(out)
	fs.StringVar(&cfg.host, "host", "127.0.0.1", "Loopback listen address")
	fs.IntVar(&cfg.port, "port", 8802, "Listen port; 0 picks a free port and prints it")
	fs.StringVar(&cfg.db, "db", "data/helpdesk.sqlite", "SQLite file (never reset by startup)")
	fs.StringVar(&cfg.public, "public", "", "Serve the client from this directory instead of the files in the binary")
	fs.BoolVar(&cfg.demo, "demo", false, "Seed the synthetic company when the database is empty")
	fs.StringVar(&cfg.seedSize, "seed-size", "full", "Size of the demo seed: small or full")
	fs.BoolVar(&cfg.simulate, "simulate", false, "Simulated activity: a colleague or customer acts every interval (needs --demo)")
	fs.DurationVar(&cfg.interval, "simulate-interval", 8*time.Second, "Time between simulated events")
	fs.StringVar(&cfg.createAdmin, "create-admin", "", "Make the first administrator of a desk without demo data, with this email address, and stop; asks for the password")
	fs.StringVar(&cfg.adminName, "admin-name", "", "The administrator's name, with --create-admin")
	clock := fs.String("clock", "", "Start the server clock at this RFC 3339 instant (needs --demo; use a fresh --db)")
	if err := fs.Parse(args); err != nil {
		return cfg, err
	}
	ip := net.ParseIP(cfg.host)
	if ip == nil || !ip.IsLoopback() {
		return cfg, errors.New("Helpdesk binds to a loopback address only: sign-in uses synthetic demo passwords.")
	}
	if cfg.seedSize != "small" && cfg.seedSize != "full" {
		return cfg, fmt.Errorf("--seed-size is %q: use small or full.", cfg.seedSize)
	}
	if cfg.createAdmin != "" && cfg.demo {
		return cfg, errors.New("--create-admin is for a desk without --demo: the demo has its own administrator.")
	}
	if *clock != "" {
		if !cfg.demo {
			return cfg, errors.New("--clock needs --demo: a real desk never runs on a false clock.")
		}
		t, err := time.Parse(time.RFC3339, *clock)
		if err != nil {
			return cfg, fmt.Errorf("--clock %q is not an RFC 3339 time such as 2026-12-09T10:30:00+01:00.", *clock)
		}
		cfg.clock = t.UTC()
	}
	return cfg, nil
}

// clockFrom answers the given instant plus the time since the process started.
func clockFrom(start time.Time) func() time.Time {
	began := time.Now()
	return func() time.Time { return start.Add(time.Since(began)).UTC().Truncate(time.Second) }
}

func main() {
	cfg, err := parseFlags(os.Args[1:], os.Stderr)
	if errors.Is(err, flag.ErrHelp) {
		return
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "helpdesk:", err)
		os.Exit(2)
	}
	now := realClock
	if !cfg.clock.IsZero() {
		now = clockFrom(cfg.clock)
	}
	var files fs.FS = clientpublic.Files
	if cfg.public != "" {
		files = os.DirFS(cfg.public)
	}
	srv, err := newServer(cfg.db, now, cfg.demo, files)
	if err != nil {
		log.Fatal(err)
	}
	defer srv.app.Close()
	store := srv.store
	if cfg.createAdmin != "" {
		if err = runCreateAdmin(store, now(), cfg, os.Stdin, os.Stdout); err != nil {
			fmt.Fprintln(os.Stderr, "helpdesk:", err)
			srv.app.Close()
			os.Exit(1)
		}
		return
	}
	if cfg.demo {
		if line := demoRefusal(store); line != "" {
			fmt.Fprintln(os.Stderr, "helpdesk:", line)
			srv.app.Close()
			os.Exit(1)
		}
		isEmpty, err := store.empty()
		if err != nil {
			log.Fatal(err)
		}
		if isEmpty {
			size := fullSeed
			if cfg.seedSize == "small" {
				size = smallSeed
			}
			started := time.Now()
			if err = seedDemo(store, localDay(now()), size); err != nil {
				log.Fatal(err)
			}
			fmt.Printf("Seeded %d tickets in %s\n", size.Tickets, time.Since(started).Round(time.Millisecond))
		} else {
			if err = seedMissingAreas(store, localDay(now()), fullSeed); err != nil {
				log.Fatal(err)
			}
			if line := olderSeedNotice(store); line != "" {
				fmt.Println(line)
			}
		}
	}
	if isEmpty, err := store.empty(); err == nil && isEmpty {
		fmt.Println("Nobody can sign in yet: stop the server and run it once with --create-admin <email>.")
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(cfg.host, fmt.Sprint(cfg.port)))
	if err != nil {
		log.Fatal(err)
	}
	// Rows made before the state columns existed get their derived values once.
	if err = backfillOnce(store, now()); err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Helpdesk ready at http://%s\n", listener.Addr())
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if cfg.demo && cfg.simulate {
		line, err := demoCatchUp(store, now())
		if err != nil {
			log.Fatal(err)
		}
		if line != "" {
			fmt.Println(line)
		}
		go srv.runTicker(ctx, cfg.interval)
	}
	go srv.runScheduler(ctx)
	if err = srv.app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}

// backfillOnce runs backfillDerived in its own transaction.
func backfillOnce(store *Store, now time.Time) error {
	tx, err := store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err = backfillDerived(tx, now); err != nil {
		return err
	}
	return tx.Commit()
}

// localDay is the start of the local (Europe/Oslo) calendar day of an instant: the "today"
// the seed is built around (COMMON 1.4).
func localDay(t time.Time) time.Time {
	zone, err := time.LoadLocation("Europe/Oslo")
	if err != nil {
		return t.UTC().Truncate(24 * time.Hour)
	}
	y, m, d := t.In(zone).Date()
	return time.Date(y, m, d, 0, 0, 0, 0, zone).UTC()
}
