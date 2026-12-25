package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// options are the flags of COMMON 1.2.
type options struct {
	host, database, public, clock string
	port                          int
	demo, simulate                bool
	seedSize                      string
	simulateInterval              time.Duration
}

// parseOptions reads the command line and checks it. A bad flag is an error with one line
// that says why; main prints it and exits.
func parseOptions(args []string, out io.Writer) (options, error) {
	var o options
	fs := flag.NewFlagSet("fleet", flag.ContinueOnError)
	fs.SetOutput(out)
	fs.StringVar(&o.host, "host", "127.0.0.1", "Loopback address to listen on")
	fs.IntVar(&o.port, "port", 8803, "TCP port; 0 picks a free port")
	fs.StringVar(&o.database, "db", "data/fleet.sqlite", "SQLite file (never reset by startup)")
	fs.StringVar(&o.public, "public", "", "Directory of the compiled client; empty means the files built into the program")
	fs.BoolVar(&o.demo, "demo", false, "Seed an empty database with synthetic data and list demo users")
	fs.StringVar(&o.seedSize, "seed-size", "full", "Size of the demo seed: small or full")
	fs.BoolVar(&o.simulate, "simulate", false, "Simulate activity as System: stops, routes, new orders (needs --demo)")
	fs.DurationVar(&o.simulateInterval, "simulate-interval", 8*time.Second, "Time between simulated events")
	fs.StringVar(&o.clock, "clock", "", "Start the server clock at this RFC 3339 time (needs --demo)")
	if err := fs.Parse(args); err != nil {
		return o, err
	}
	if o.seedSize != "small" && o.seedSize != "full" {
		return o, errors.New("--seed-size must be small or full")
	}
	if o.simulateInterval <= 0 {
		return o, errors.New("--simulate-interval must be positive")
	}
	if ip := net.ParseIP(o.host); ip == nil || !ip.IsLoopback() {
		return o, errors.New("Fleet serves synthetic data and must bind to a loopback address (--host 127.0.0.1)")
	}
	if _, err := startClock(o.demo, o.clock, time.Now); err != nil {
		return o, err
	}
	return o, nil
}

func main() {
	o, err := parseOptions(os.Args[1:], os.Stderr)
	if err != nil {
		if !errors.Is(err, flag.ErrHelp) {
			fmt.Fprintln(os.Stderr, "fleet:", err)
		}
		os.Exit(2)
	}
	now, _ := startClock(o.demo, o.clock, time.Now)
	srv, err := openServer(o.database, o.public, now, o.demo)
	if err != nil {
		log.Fatal(err)
	}
	defer srv.app.Close()
	store := srv.store
	if o.demo {
		// The seed is built around the local date of the server clock (Europe/Oslo).
		began := time.Now()
		if err := seedDemo(store, now().In(osloZone()), o.seedSize); err != nil {
			log.Fatal(err)
		}
		if store.count("orders") > 0 {
			fmt.Printf("Seeded %d orders, %d stops (%s) in %s\n", store.count("orders"), store.count("stops"), o.seedSize, time.Since(began).Round(time.Millisecond))
		}
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(o.host, fmt.Sprint(o.port)))
	if err != nil {
		log.Fatal(err)
	}
	if o.demo && o.simulate {
		began := time.Now()
		if err := srv.rollForward(now()); err != nil {
			log.Printf("day roll: %v", err)
		} else if took := time.Since(began); took > time.Second {
			fmt.Printf("Rolled the database to today in %s\n", took.Round(time.Millisecond))
		}
	}
	fmt.Printf("Fleet ready at http://%s\n", listener.Addr())
	if o.demo && o.simulate {
		ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer stop()
		go srv.runTicker(ctx, o.simulateInterval)
	}
	if err = srv.app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
