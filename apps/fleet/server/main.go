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
	"path/filepath"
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
	fs.StringVar(&o.public, "public", "public", "Directory of the compiled client")
	fs.BoolVar(&o.demo, "demo", false, "Seed an empty database with synthetic data and list demo users")
	fs.StringVar(&o.seedSize, "seed-size", "full", "Size of the demo seed: small or full")
	fs.BoolVar(&o.simulate, "simulate", false, "Simulate activity (the ticker arrives in a later slice)")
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
	if dir := filepath.Dir(o.database); dir != "." {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			log.Fatal(err)
		}
	}
	store, err := openStore(o.database)
	if err != nil {
		log.Fatal(err)
	}
	defer store.db.Close()
	store.expireIdempotency(now())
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
	srv := buildServer(store, o.public, filepath.Dir(o.database), o.demo)
	srv.now = now
	server := &http.Server{Handler: srv, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Fleet ready at http://%s\n", listener.Addr())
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
