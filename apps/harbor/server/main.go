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
	address := flag.String("addr", "127.0.0.1:8084", "Loopback listen address")
	database := flag.String("db", "data/harbor.sqlite", "SQLite file (never reset by startup)")
	public := flag.String("public", "public", "Compiled Elm assets")
	demo := flag.Bool("demo", false, "Enable synthetic persona sign-in; local evaluation only")
	flag.Parse()
	if !*demo {
		log.Fatal("This build requires --demo and synthetic data. Production authentication is not configured.")
	}
	host, _, e := net.SplitHostPort(*address)
	if e != nil {
		log.Fatal(e)
	}
	ip := net.ParseIP(host)
	if ip == nil || !ip.IsLoopback() {
		log.Fatal("Demo mode must bind to a loopback address.")
	}
	store, e := openStore(*database)
	if e != nil {
		log.Fatal(e)
	}
	defer store.db.Close()
	if e = store.seed(); e != nil {
		log.Fatal(e)
	}
	listener, e := net.Listen("tcp", *address)
	if e != nil {
		log.Fatal(e)
	}
	server := &http.Server{Handler: newServer(store, *public, *demo), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Harbor ready at http://%s\n", listener.Addr())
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
	if e = server.Serve(listener); e != nil && e != http.ErrServerClosed {
		log.Fatal(e)
	}
	// Serve returns when a shutdown starts; wait for the in-flight requests before the
	// deferred database close.
	<-drained
}
