package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"
	_ "time/tzdata" // Oslo dates work on a machine without a time zone database
)

// options are the command-line flags of COMMON 1.2.
type options struct {
	host, database, public, seedSize string
	port                             int
	demo                             bool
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
	fs.StringVar(&o.public, "public", "public", "Compiled Elm assets")
	fs.BoolVar(&o.demo, "demo", false, "Seed an empty database with the demo company and list the demo users")
	fs.StringVar(&o.seedSize, "seed-size", "full", "Size of the demo company: small or full")
	clock := fs.String("clock", "", "Start the server's clock at this RFC 3339 instant (demo only; use a fresh --db)")
	if err := fs.Parse(args); err != nil {
		return o, err
	}
	if o.seedSize != "full" && o.seedSize != "small" {
		return o, errors.New("--seed-size is small or full")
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
	store, err := openStore(o.database)
	if err != nil {
		log.Fatal(err)
	}
	defer store.db.Close()
	if o.demo {
		if err = store.checkSeedVersion(); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		if err = seedDemo(store, osloMidnight(clockFor(o, started)()), size); err != nil {
			log.Fatal(err)
		}
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(o.host, strconv.Itoa(o.port)))
	if err != nil {
		log.Fatal(err)
	}
	app := newServer(store, o.public, o.demo)
	app.now = clockFor(o, started)
	server := &http.Server{Handler: app, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Tracker ready at http://%s\n", listener.Addr())
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	drained := make(chan struct{})
	go func() {
		defer close(drained)
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
	}()
	if err = server.Serve(listener); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}
	<-drained
}
