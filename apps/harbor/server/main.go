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
)

// clock is the one place the server reads the time. Handlers call clock(); tests set it and
// --clock (with --demo) replaces it. Only this line and parseConfig below call time.Now().
var clock = func() time.Time { return time.Now() }

type config struct {
	host, database, public string
	port                   int
	demo                   bool
	size                   seedSize
	simulate               bool
	every                  time.Duration
	start                  time.Time // the --clock instant; zero when the real clock is used
}

// parseConfig reads the flags of COMMON 1.2.
func parseConfig(args []string, output io.Writer) (config, error) {
	var c config
	set := flag.NewFlagSet("harbor", flag.ContinueOnError)
	set.SetOutput(output)
	set.StringVar(&c.host, "host", "127.0.0.1", "Loopback listen address")
	set.IntVar(&c.port, "port", 8084, "Listen port; 0 picks a free port")
	set.StringVar(&c.database, "db", "data/harbor-v2.sqlite", "SQLite file (never reset by startup)")
	set.StringVar(&c.public, "public", "", "Directory of compiled assets; empty serves the embedded files")
	set.BoolVar(&c.demo, "demo", false, "Enable synthetic persona sign-in; local evaluation only")
	set.BoolVar(&c.simulate, "simulate", false, "Let the simulated customers and suppliers act now and then")
	set.DurationVar(&c.every, "simulate-interval", 45*time.Second, "Time between two simulated events")
	at := set.String("clock", "", "Start the server clock at this RFC 3339 instant (needs --demo)")
	sizeName := set.String("seed-size", "small", "Size of a new database: small or full")
	if e := set.Parse(args); e != nil {
		return c, e
	}
	var e error
	if c.size, e = parseSeedSize(*sizeName); e != nil {
		return c, e
	}
	if !c.demo {
		return c, errors.New("this build requires --demo and synthetic data: production authentication is not configured")
	}
	if c.every < 100*time.Millisecond {
		return c, errors.New("--simulate-interval must be at least 100ms")
	}
	if c.port < 0 || c.port > 65535 {
		return c, errors.New("--port must be between 0 and 65535")
	}
	ip := net.ParseIP(c.host)
	if ip == nil || !ip.IsLoopback() {
		return c, errors.New("demo mode must bind to a loopback address")
	}
	if *at != "" {
		start, e := time.Parse(time.RFC3339, *at)
		if e != nil {
			return c, fmt.Errorf("--clock %q is not an RFC 3339 instant", *at)
		}
		c.start = start
	}
	return c, nil
}

// applyClock makes clock() answer the configured instant plus the time since the process started.
func (c config) applyClock() {
	if c.start.IsZero() {
		return
	}
	began := time.Now()
	clock = func() time.Time { return c.start.Add(time.Since(began)) }
}

func main() {
	c, e := parseConfig(os.Args[1:], os.Stderr)
	if e != nil {
		if !errors.Is(e, flag.ErrHelp) {
			log.Print(e)
		}
		os.Exit(2)
	}
	c.applyClock()
	store, e := openStore(c.database)
	if e != nil {
		log.Fatal(e)
	}
	defer store.db.Close()
	if e = seedDemo(store, clock(), c.size); e != nil {
		log.Fatal(e)
	}
	if _, e = store.publishDuePrices(); e != nil {
		log.Fatal(e)
	}
	listener, e := net.Listen("tcp", net.JoinHostPort(c.host, strconv.Itoa(c.port)))
	if e != nil {
		log.Fatal(e)
	}
	server := &http.Server{Handler: newServer(store, c.public, c.demo), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Harbor ready at http://%s\n", listener.Addr())
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	simulated := make(chan struct{})
	if c.simulate {
		t, e := newTicker(store, uint64(clock().UnixNano()))
		if e != nil {
			log.Fatal(e)
		}
		go func() { defer close(simulated); t.run(ctx, c.every) }()
	} else {
		close(simulated)
	}
	published := make(chan struct{})
	go func() { defer close(published); store.keepPublishing(ctx) }()
	drained := make(chan struct{})
	go func() {
		defer close(drained)
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
	}()
	if e = server.Serve(listener); e != nil && e != http.ErrServerClosed {
		log.Fatal(e)
	}
	// Serve returns when a shutdown starts; wait for the in-flight requests before the
	// deferred database close.
	<-drained
	<-simulated
	<-published
}
