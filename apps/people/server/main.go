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
	port := flag.Int("port", 8804, "Port to listen on; 0 picks a free port")
	database := flag.String("db", "data/people.sqlite", "SQLite file (never reset by startup)")
	public := flag.String("public", "public", "Compiled Elm assets")
	demo := flag.Bool("demo", false, "Seed a synthetic company when the database is empty; local evaluation only")
	flag.Parse()
	ip := net.ParseIP(*host)
	if ip == nil || !ip.IsLoopback() {
		log.Fatal("People is a demo application and must bind to a loopback address.")
	}
	db, err := openDB(*database)
	if err != nil {
		log.Fatal(err)
	}
	defer db.Close()
	if *demo {
		if err := seedCompany(db, 3000); err != nil {
			log.Fatal(err)
		}
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Handler: newServer(db, *public, time.Now), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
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
