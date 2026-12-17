package main

import (
	"context"
	"database/sql"
	"flag"
	"fmt"
	"log"
	"net"
	"strconv"
	"time"

	clientpublic "klar-people/public"
)

// seedSizes maps --seed-size to a seed.
var seedSizes = map[string]seedSize{"small": smallSeed, "full": fullSeed}

// parseClock reads the value of --clock: an RFC 3339 moment, or a plain
// YYYY-MM-DD, which means 00:00 that day in Europe/Oslo.
func parseClock(v string) (time.Time, error) {
	if t, err := time.Parse(time.RFC3339, v); err == nil {
		return t, nil
	}
	if t, err := time.ParseInLocation("2006-01-02", v, osloZone); err == nil {
		return t, nil
	}
	return time.Time{}, fmt.Errorf("--clock %q is not an RFC 3339 moment or a date as YYYY-MM-DD", v)
}

// resolveClock gives the server's clock. --clock is for demos and tests, so it
// is honoured only together with --demo; the clock then runs on from the
// given moment.
func resolveClock(demo bool, clock string, real func() time.Time) (func() time.Time, error) {
	if clock == "" {
		return real, nil
	}
	if !demo {
		return nil, fmt.Errorf("--clock is only honoured together with --demo; start with --demo --clock %s and a fresh --db", clock)
	}
	start, err := parseClock(clock)
	if err != nil {
		return nil, err
	}
	began := real()
	return func() time.Time { return start.Add(real().Sub(began)) }, nil
}

func main() {
	host := flag.String("host", "127.0.0.1", "Loopback address to listen on")
	port := flag.Int("port", 8804, "Port to listen on; 0 picks a free port")
	database := flag.String("db", "data/people.sqlite", "SQLite file (never reset by startup)")
	public := flag.String("public", "", "Serve the client from this directory instead of the embedded files")
	demo := flag.Bool("demo", false, "Seed a synthetic company when the database is empty; local evaluation only")
	seedSize := flag.String("seed-size", "full", "Size of the demo seed: small or full")
	simulate := flag.Bool("simulate", false, "Simulated activity: one event a company would have every --simulate-interval")
	interval := flag.Duration("simulate-interval", 8*time.Second, "Time between simulated events")
	clock := flag.String("clock", "", "Start the server clock at this RFC 3339 moment or YYYY-MM-DD; needs --demo")
	flag.Parse()
	ip := net.ParseIP(*host)
	if ip == nil || !ip.IsLoopback() {
		log.Fatal("People is a demo application and must bind to a loopback address.")
	}
	if *public == "" {
		clientFiles = clientpublic.Files
	}
	size, ok := seedSizes[*seedSize]
	if !ok {
		log.Fatal("--seed-size must be small or full.")
	}
	now, err := resolveClock(*demo, *clock, time.Now)
	if err != nil {
		log.Fatal(err)
	}
	var seed func(*sql.DB) error
	if *demo {
		seed = func(db *sql.DB) error { return seedDemo(db, now().In(osloZone), size) }
	}
	server, err := newServer(*database, *public, now, *demo, seed)
	if err != nil {
		log.Fatal(err)
	}
	defer server.app.Close()
	if *simulate {
		ctx, stop := context.WithCancel(context.Background())
		defer stop()
		server.startTicker(ctx, *interval)
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	// The automatically assigned port is printed so scripts can find it.
	fmt.Printf("People ready at http://%s\n", listener.Addr())
	if err := server.app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
