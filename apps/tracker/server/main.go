package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"strconv"
	"time"
	_ "time/tzdata" // Oslo dates work on a machine without a time zone database
)

// options are the command-line flags of COMMON 1.2.
type options struct {
	host, database, public, seedSize string
	port                             int
	demo                             bool
	simulate                         bool
	simulateEvery                    time.Duration
	clock                            time.Time
	hasClock                         bool
}

// parseFlags reads the flags. --clock is for demos and tests: without --demo, or with a value
// that is not RFC 3339, it is an error, and so is a host that is not a loopback address.
func parseFlags(args []string, output io.Writer) (options, error) {
	var o options
	fs := flag.NewFlagSet("tracker", flag.ContinueOnError)
	fs.SetOutput(output)
	fs.StringVar(&o.host, "host", "127.0.0.1", "Loopback address to listen on")
	fs.IntVar(&o.port, "port", 8805, "Port to listen on; 0 picks a free port")
	fs.StringVar(&o.database, "db", "data/tracker.sqlite", "SQLite file (never reset by startup)")
	fs.StringVar(&o.public, "public", "", "Folder with the built client; empty means the files compiled into the program")
	fs.BoolVar(&o.demo, "demo", false, "Seed an empty database with the demo company and list the demo users")
	fs.StringVar(&o.seedSize, "seed-size", "full", "Size of the demo company: small or full")
	fs.BoolVar(&o.simulate, "simulate", false, "Make the demo company move: one simulated event per interval (demo only)")
	fs.DurationVar(&o.simulateEvery, "simulate-interval", 8*time.Second, "Time between simulated events")
	clock := fs.String("clock", "", "Start the server's clock at this RFC 3339 instant (demo only; use a fresh --db)")
	if err := fs.Parse(args); err != nil {
		return o, err
	}
	if o.seedSize != "full" && o.seedSize != "small" {
		return o, errors.New("--seed-size is small or full")
	}
	if o.simulate && !o.demo {
		return o, errors.New("--simulate is for demos: give --demo as well")
	}
	if o.simulateEvery <= 0 {
		return o, errors.New("--simulate-interval must be positive")
	}
	if *clock != "" {
		if !o.demo {
			return o, errors.New("--clock is for demos: give --demo as well")
		}
		t, err := time.Parse(time.RFC3339, *clock)
		if err != nil {
			return o, fmt.Errorf("--clock must be an RFC 3339 instant such as 2026-12-16T10:00:00+01:00: %v", err)
		}
		o.clock, o.hasClock = t, true
	}
	if ip := net.ParseIP(o.host); ip == nil || !ip.IsLoopback() {
		return o, errors.New("Tracker binds to a loopback address only.")
	}
	return o, nil
}

// clockFor answers the given instant plus the time since the process started.
func clockFor(o options, started time.Time) func() time.Time {
	if !o.hasClock {
		return realNow
	}
	return func() time.Time { return o.clock.Add(time.Since(started)) }
}

func main() {
	started := time.Now()
	o, err := parseFlags(os.Args[1:], os.Stderr)
	if err != nil {
		if !errors.Is(err, flag.ErrHelp) {
			fmt.Fprintln(os.Stderr, err)
		}
		os.Exit(2)
	}
	size := fullSeed
	if o.seedSize == "small" {
		size = smallSeed
	}
	app, err := newServer(o.database, o.public, o.demo)
	if err != nil {
		log.Fatal(err)
	}
	app.now = clockFor(o, started)
	defer app.app.Close()
	if o.demo {
		if err = app.store.checkSeedVersion(); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		if err = seedDemo(app.store, osloMidnight(app.now()), size); err != nil {
			log.Fatal(err)
		}
	}
	if err = catchUpSnapshots(app.store.db, app.now()); err != nil {
		log.Fatal(err)
	}
	stop := make(chan struct{})
	defer close(stop)
	go runSnapshotTicker(app.store.db, app.now, 10*time.Minute, stop, nil)
	go app.runCleanup(time.Hour, stop)
	if o.simulate {
		go runTicker(app.app, app.now, o.simulateEvery, stop)
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(o.host, strconv.Itoa(o.port)))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Tracker ready at http://%s\n", listener.Addr())
	if err = app.app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
