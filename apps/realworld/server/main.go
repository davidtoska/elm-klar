// Conduit is a local RealWorld demo. Identity selection is deliberately password-free.
package main

import (
	"flag"
	"fmt"
	"log"
	"net"
	"os"
	"path/filepath"
)

func main() {
	addr := flag.String("addr", "127.0.0.1:8092", "loopback listen address")
	dbPath := flag.String("db", "data/realworld.sqlite", "SQLite database")
	public := flag.String("public", "public", "compiled Elm assets")
	flag.Parse()
	host, _, err := net.SplitHostPort(*addr)
	if err != nil || net.ParseIP(host) == nil || !net.ParseIP(host).IsLoopback() {
		log.Fatal("This password-free demo must bind to a loopback IP address.")
	}
	if err := os.MkdirAll(filepath.Dir(*dbPath), 0755); err != nil {
		log.Fatal(err)
	}
	app, err := newApp(*dbPath, os.DirFS(*public))
	if err != nil {
		log.Fatal(err)
	}
	defer app.Close()
	if err := seed(app.DB()); err != nil {
		log.Fatal(err)
	}
	listener, err := net.Listen("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Klar RealWorld: http://%s\n", listener.Addr())
	if err := app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
