package main

import (
	"context"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"
	_ "time/tzdata" // zone offsets in the session answer must not depend on the machine

	"klar-pulse/public"
)

// clockFor reads --clock. The clock is frozen at that moment: it moves only through
// POST /api/simulator/step (slice S7). It is honoured only with --demo.
func clockFor(value string, demo, simulate bool) (func() time.Time, error) {
	if value == "" {
		return func() time.Time { return time.Now().UTC() }, nil
	}
	if !demo {
		return nil, fmt.Errorf("--clock is for demos and tests: it needs --demo")
	}
	if simulate {
		return nil, fmt.Errorf("--clock freezes the clock and cannot be used with --simulate")
	}
	t, err := time.Parse(time.RFC3339, value)
	if err != nil {
		return nil, fmt.Errorf("--clock %q is not an RFC 3339 moment such as 2026-12-13T12:00:00Z", value)
	}
	return func() time.Time { return t }, nil
}

func main() {
	host := flag.String("host", "127.0.0.1", "Loopback address to listen on")
	port := flag.Int("port", 8806, "Port to listen on; 0 picks a free port")
	database := flag.String("db", "data/pulse.sqlite", "SQLite file (never reset by startup)")
	public_ := flag.String("public", "", "Directory of the compiled client; empty means the embedded files")
	demo := flag.Bool("demo", false, "Seed an empty database with the demo company and list the demo users")
	seedName := flag.String("seed-size", "full", "Seed size: small or full")
	simulate := flag.Bool("simulate", false, "Run the simulated platform (slice S7)")
	flag.Duration("simulate-interval", 8*time.Second, "Time between simulation steps")
	clock := flag.String("clock", "", "Freeze the server clock at this RFC 3339 moment (needs --demo)")
	flag.Parse()

	ip := net.ParseIP(*host)
	if ip == nil || !ip.IsLoopback() {
		log.Fatal("Pulse binds to a loopback address only.")
	}
	size, ok := seedSizeNamed(*seedName)
	if !ok {
		log.Fatalf("--seed-size is small or full, not %q", *seedName)
	}
	now, err := clockFor(*clock, *demo, *simulate)
	if err != nil {
		log.Fatal(err)
	}
	var files fs.FS = public.Files
	if *public_ != "" {
		files = os.DirFS(*public_)
	}
	store, err := openStore(*database)
	if err != nil {
		log.Fatal(err)
	}
	defer store.db.Close()
	if *demo {
		seedProgress = func(line string) { fmt.Println(line) }
		if err = seedDemo(store, now(), size); err != nil {
			log.Fatal(err)
		}
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Handler: newServer(store, files, *demo, now), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Pulse ready at http://%s\n", listener.Addr())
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
