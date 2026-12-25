package main

import (
	"bytes"
	"context"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"os"
	"strconv"
	"time"
	_ "time/tzdata"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// config is what the flags say (COMMON 1.2 plus --poll-ms and the test-only --fault).
type config struct {
	host        string
	port        int
	db          string
	demo        bool
	seedSize    string
	simulate    bool
	simInterval time.Duration
	clockAt     time.Time
	hasClock    bool
	pollMs      int
	fault       string
	public      string
}

// parseFlags reads the command line. Refusals are errors with the one line the server prints.
func parseFlags(args []string) (config, error) {
	var cfg config
	var clock string
	fs := flag.NewFlagSet("console", flag.ContinueOnError)
	var out bytes.Buffer
	fs.SetOutput(&out)
	fs.StringVar(&cfg.host, "host", "127.0.0.1", "Listen host (loopback only)")
	fs.IntVar(&cfg.port, "port", 8808, "Listen port; 0 picks a free port and prints it")
	fs.StringVar(&cfg.db, "db", "data/console.sqlite", "SQLite file (never reset by startup)")
	fs.BoolVar(&cfg.demo, "demo", false, "Seed the demo company and register the demo routes")
	fs.StringVar(&cfg.seedSize, "seed-size", "full", "Demo seed size: small or full")
	fs.BoolVar(&cfg.simulate, "simulate", false, "Simulated activity: members, usage, webhooks, payments")
	fs.DurationVar(&cfg.simInterval, "simulate-interval", 8*time.Second, "Time between simulated events")
	fs.StringVar(&clock, "clock", "", "Start the server clock at this RFC 3339 time (needs --demo)")
	fs.IntVar(&cfg.pollMs, "poll-ms", 10000, "Milliseconds between the client's change polls")
	fs.StringVar(&cfg.fault, "fault", "", "Test only: answer 500 on this API path, or on several separated by commas (needs --demo)")
	fs.StringVar(&cfg.public, "public", "", "Serve the client from this directory instead of the embedded files")
	if err := fs.Parse(args); err != nil {
		return cfg, errors.New(out.String() + err.Error())
	}
	ip := net.ParseIP(cfg.host)
	if ip == nil || !ip.IsLoopback() {
		return cfg, errors.New("Console is a demo and binds to a loopback address only.")
	}
	if cfg.fault != "" && !cfg.demo {
		return cfg, errors.New("--fault needs --demo")
	}
	if clock != "" {
		if !cfg.demo {
			return cfg, errors.New("--clock needs --demo")
		}
		t, err := time.Parse(time.RFC3339, clock)
		if err != nil {
			return cfg, errors.New("--clock must be an RFC 3339 time such as 2026-12-13T09:00:00Z")
		}
		cfg.clockAt, cfg.hasClock = t, true
	}
	if cfg.seedSize != "small" && cfg.seedSize != "full" {
		return cfg, errors.New("--seed-size must be small or full")
	}
	if cfg.pollMs < 100 {
		return cfg, errors.New("--poll-ms must be at least 100")
	}
	return cfg, nil
}

// clock is the server's one clock: the real one, or --clock plus the time since the start.
func (cfg config) clock() func() time.Time {
	if !cfg.hasClock {
		return func() time.Time { return time.Now().UTC() }
	}
	began := time.Now()
	return func() time.Time { return cfg.clockAt.Add(time.Since(began)).UTC() }
}

// osloDay is the local date (Europe/Oslo) of a moment, as midnight UTC of that date.
func osloDay(t time.Time) time.Time {
	loc, err := time.LoadLocation("Europe/Oslo")
	if err != nil {
		loc = time.UTC
	}
	y, m, d := t.In(loc).Date()
	return time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
}

func main() {
	cfg, err := parseFlags(os.Args[1:])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	klar.PasswordRounds = 100_000 // a demo: sign-in stays quick; a stored hash carries its own count
	app, err := newServer(cfg.db, cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer app.app.Close()
	if cfg.demo { // seedDemo makes the indexes itself, after its bulk inserts
		started := time.Now()
		size := smallSeed
		if cfg.seedSize == "full" {
			size = fullSeed
		}
		if err := seedDemo(app.store, osloDay(app.now()), size); err != nil {
			log.Fatal(err)
		}
		log.Printf("demo data ready (%s)", time.Since(started).Round(time.Millisecond))
	} else if err := ensureIndexes(app.store.db); err != nil {
		log.Fatal(err)
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(cfg.host, strconv.Itoa(cfg.port)))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Console ready at http://%s\n", listener.Addr())
	if cfg.simulate {
		ctx, stop := context.WithCancel(context.Background())
		defer stop()
		go runTicker(ctx, app, cfg.simInterval)
	}
	if err := app.app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
