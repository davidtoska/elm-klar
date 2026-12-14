package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"
)

func main() {
	host := flag.String("host", "127.0.0.1", "Listen host (loopback only)")
	port := flag.Int("port", 8801, "Listen port; 0 picks a free port and prints it")
	database := flag.String("db", "data/ledger.sqlite", "SQLite file (never reset by startup)")
	public := flag.String("public", "public", "Compiled Elm assets")
	demo := flag.Bool("demo", false, "Seed the demo company when the database has no users")
	seedName := flag.String("seed-size", "full", "Demo volume: empty, small or full")
	clockFlag := flag.String("clock", "", "Start the server clock at this RFC 3339 time (needs --demo)")
	flag.Bool("simulate", false, "Simulated activity (not built yet)")
	flag.Duration("simulate-interval", 8*time.Second, "Time between simulated steps")
	flag.Parse()

	size, err := parseSeedSize(*seedName)
	if err != nil {
		log.Fatal(err)
	}
	start, err := parseClock(*clockFlag, *demo)
	if err != nil {
		log.Fatal(err)
	}
	clock := func() time.Time { return time.Now().UTC() }
	if !start.IsZero() {
		clock = clockFrom(start)
	}

	ip := net.ParseIP(*host)
	if ip == nil || !ip.IsLoopback() {
		log.Fatal("Ledger is a demo and binds to a loopback address only.")
	}
	store, err := openStore(*database)
	if err != nil {
		log.Fatal(err)
	}
	defer store.db.Close()
	_ = purgeIdempotency(store.db, clock())
	if *demo {
		started := time.Now()
		if err := seedDemo(store, osloDay(clock()), size); err != nil {
			log.Fatal(err)
		}
		log.Printf("demo data ready (%s)", time.Since(started).Round(time.Millisecond))
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	app := newServer(store, *public, *demo)
	app.now = clock
	server := &http.Server{Handler: app, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Ledger ready at http://%s\n", listener.Addr())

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
	if err := server.Serve(listener); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}
	<-drained
}
