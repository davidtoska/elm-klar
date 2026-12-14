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

// seedSizes maps --seed-size to a head count (the seed's own signature changes in S3b).
var seedSizes = map[string]int{"small": 150, "full": 3000}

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
	public := flag.String("public", "public", "Compiled Elm assets")
	demo := flag.Bool("demo", false, "Seed a synthetic company when the database is empty; local evaluation only")
	seedSize := flag.String("seed-size", "full", "Size of the demo seed: small or full")
	_ = flag.Bool("simulate", false, "Simulated activity (accepted; the ticker arrives in a later slice)")
	_ = flag.Duration("simulate-interval", 8*time.Second, "Time between simulated events")
	clock := flag.String("clock", "", "Start the server clock at this RFC 3339 moment or YYYY-MM-DD; needs --demo")
	flag.Parse()
	ip := net.ParseIP(*host)
	if ip == nil || !ip.IsLoopback() {
		log.Fatal("People is a demo application and must bind to a loopback address.")
	}
	n, ok := seedSizes[*seedSize]
	if !ok {
		log.Fatal("--seed-size must be small or full.")
	}
	now, err := resolveClock(*demo, *clock, time.Now)
	if err != nil {
		log.Fatal(err)
	}
	db, err := openDB(*database)
	if err != nil {
		log.Fatal(err)
	}
	defer db.Close()
	if *demo {
		if err := seedCompany(db, n); err != nil {
			log.Fatal(err)
		}
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Handler: newServer(db, *public, now, *demo), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	// The automatically assigned port is printed so scripts can find it.
	fmt.Printf("People ready at http://%s\n", listener.Addr())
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
