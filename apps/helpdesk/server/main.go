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
	"syscall"
	"time"
)

func main() {
	host := flag.String("host", "127.0.0.1", "Loopback listen address")
	port := flag.Int("port", 8802, "Listen port; 0 picks a free port and prints it")
	database := flag.String("db", "data/helpdesk.sqlite", "SQLite file (never reset by startup)")
	public := flag.String("public", "public", "Compiled Elm assets")
	demo := flag.Bool("demo", false, "Seed the synthetic company when the database is empty")
	flag.Parse()
	ip := net.ParseIP(*host)
	if ip == nil || !ip.IsLoopback() {
		log.Fatal("Helpdesk binds to a loopback address only: sign-in uses synthetic demo passwords.")
	}
	store, err := openStore(*database)
	if err != nil {
		log.Fatal(err)
	}
	defer store.db.Close()
	if *demo {
		isEmpty, err := store.empty()
		if err != nil {
			log.Fatal(err)
		}
		if isEmpty {
			started := time.Now()
			if err = store.seed(time.Now().UTC().Truncate(time.Hour), demoSeed); err != nil {
				log.Fatal(err)
			}
			fmt.Printf("Seeded %d tickets in %s\n", demoSeed.Tickets, time.Since(started).Round(time.Millisecond))
		}
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, fmt.Sprint(*port)))
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Handler: newServer(store, *public), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Helpdesk ready at http://%s\n", listener.Addr())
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
