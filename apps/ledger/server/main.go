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
	flag.Parse()

	ip := net.ParseIP(*host)
	if ip == nil || !ip.IsLoopback() {
		log.Fatal("Ledger is a demo and binds to a loopback address only.")
	}
	store, err := openStore(*database)
	if err != nil {
		log.Fatal(err)
	}
	defer store.db.Close()
	if *demo {
		started := time.Now()
		if err := ensureSeed(store, time.Now().UTC()); err != nil {
			log.Fatal(err)
		}
		log.Printf("demo data ready (%s)", time.Since(started).Round(time.Millisecond))
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Handler: newServer(store, *public), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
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
