package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net"
	"strconv"
	"time"

	client "klar-ledger/public"
)

func main() {
	host := flag.String("host", "127.0.0.1", "Listen host (loopback only)")
	port := flag.Int("port", 8801, "Listen port; 0 picks a free port and prints it")
	database := flag.String("db", "data/ledger.sqlite", "SQLite file (never reset by startup)")
	public := flag.String("public", "", "Serve the client from this directory instead of the embedded files")
	demo := flag.Bool("demo", false, "Seed the demo company when the database has no users")
	seedName := flag.String("seed-size", "full", "Demo volume: empty, small or full")
	clockFlag := flag.String("clock", "", "Start the server clock at this RFC 3339 time (needs --demo)")
	simulate := flag.Bool("simulate", false, "Make the demo company move: one simulated event per interval (needs --demo)")
	every := flag.Duration("simulate-interval", 8*time.Second, "Time between simulated steps")
	flag.Parse()
	if *simulate && !*demo {
		log.Fatal("--simulate is for demos: give --demo as well")
	}
	if *every <= 0 {
		log.Fatal("--simulate-interval must be positive")
	}

	if *public == "" {
		clientFiles = client.Files
	}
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
	app, err := newServer(*database, *public, *demo)
	if err != nil {
		log.Fatal(err)
	}
	defer app.app.Close()
	app.now = clock
	if *demo {
		started := time.Now()
		if err := seedDemo(app.store, osloDay(clock()), size); err != nil {
			log.Fatal(err)
		}
		log.Printf("demo data ready (%s)", time.Since(started).Round(time.Millisecond))
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	if *simulate {
		ctx, stop := context.WithCancel(context.Background())
		defer stop()
		go app.runTicker(ctx, *every)
	}
	fmt.Printf("Ledger ready at http://%s\n", listener.Addr())
	if err := app.app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
