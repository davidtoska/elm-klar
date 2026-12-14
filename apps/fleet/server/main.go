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
	"path/filepath"
	"syscall"
	"time"
)

func main() {
	port := flag.Int("port", 8803, "TCP port on the loopback address; 0 picks a free port")
	addr := flag.String("addr", "", "Full listen address (overrides --port), for example 127.0.0.1:0")
	database := flag.String("db", "data/fleet.sqlite", "SQLite file (never reset by startup)")
	public := flag.String("public", "public", "Compiled Elm assets")
	demo := flag.Bool("demo", false, "Seed an empty database with synthetic data and list demo users")
	flag.Parse()
	listen := *addr
	if listen == "" {
		listen = fmt.Sprintf("127.0.0.1:%d", *port)
	}
	host, _, err := net.SplitHostPort(listen)
	if err != nil {
		log.Fatal(err)
	}
	if ip := net.ParseIP(host); ip == nil || !ip.IsLoopback() {
		log.Fatal("Fleet serves synthetic data and must bind to a loopback address.")
	}
	if dir := filepath.Dir(*database); dir != "." {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			log.Fatal(err)
		}
	}
	store, err := openStore(*database)
	if err != nil {
		log.Fatal(err)
	}
	defer store.db.Close()
	store.expireIdempotency(time.Now())
	if *demo {
		if err := store.seed(time.Now()); err != nil {
			log.Fatal(err)
		}
	}
	listener, err := net.Listen("tcp", listen)
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Handler: buildServer(store, *public, filepath.Dir(*database), *demo), ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	fmt.Printf("Fleet ready at http://%s\n", listener.Addr())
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
