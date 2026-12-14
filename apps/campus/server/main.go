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
	host := flag.String("host", "127.0.0.1", "Loopback address to listen on")
	port := flag.Int("port", 8807, "Port to listen on; 0 picks a free port")
	database := flag.String("db", "data/campus.sqlite", "SQLite file (never reset by startup)")
	publicDir := flag.String("public", "", "Directory with the built client; empty means the embedded files")
	demo := flag.Bool("demo", false, "Seed an empty database with the demo school and enable the demo users")
	seedSize := flag.String("seed-size", "full", "small or full")
	flag.Bool("simulate", false, "Simulated activity (arrives with slice S21)")
	flag.Duration("simulate-interval", 8*time.Second, "Time between simulated events")
	clockFlag := flag.String("clock", "", "Start the server clock at this RFC 3339 time (needs --demo)")
	flag.Parse()

	ip := net.ParseIP(*host)
	if ip == nil || !ip.IsLoopback() {
		fmt.Fprintln(os.Stderr, "Campus binds to a loopback address only.")
		os.Exit(2)
	}
	now, err := newClock(*clockFlag, *demo)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	size := fullSeed
	switch *seedSize {
	case "full":
	case "small":
		size = smallSeed
	default:
		fmt.Fprintln(os.Stderr, "--seed-size is small or full.")
		os.Exit(2)
	}
	store, err := openStore(*database)
	if err != nil {
		log.Fatal(err)
	}
	defer store.db.Close()
	if err = pruneIdempotency(store.db, now()); err != nil {
		log.Fatal(err)
	}
	if *demo {
		if err = seedDemo(store, schoolToday(now()), size); err != nil {
			log.Fatal(err)
		}
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Handler: newServer(store, now, *demo, *publicDir), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Campus ready at http://%s\n", listener.Addr())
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
