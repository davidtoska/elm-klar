package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

func main() {
	port := flag.String("port", first(os.Getenv("PORT"), "8080"), "loopback HTTP port")
	addr := flag.String("addr", "", "listen address (overrides port)")
	assets := flag.String("assets", ".", "directory containing index.html and main.js")
	dbFile := flag.String("db", os.Getenv("CALENDAR_DB"), "SQLite path (default data/calendar.sqlite)")
	legacy := flag.String("import-json", os.Getenv("CALENDAR_DATA"), "legacy JSON imported once into a new database")
	prefix := flag.String("prefix", "", "HTTP mount prefix, for example /calendar-app")
	demo := flag.Bool("demo", false, "seed and enable demo identities")
	google := flag.String("google-client-id", os.Getenv("GOOGLE_CLIENT_ID"), "optional Google import client id")
	flag.Parse()
	appDir, err := filepath.Abs(*assets)
	if err != nil {
		log.Fatal(err)
	}
	if *dbFile == "" {
		*dbFile = filepath.Join(appDir, "data", "calendar.sqlite")
	}
	if *legacy == "" && !flagWasSet("import-json") {
		*legacy = filepath.Join(appDir, "server", "data.json")
		oldPath := filepath.Join(appDir, "..", "..", "calendar", "server", "data.json")
		if _, err := os.Stat(oldPath); err == nil {
			*legacy = oldPath
		}
	}
	s, err := openStore(*dbFile)
	if err != nil {
		log.Fatal(err)
	}
	defer s.db.Close()
	if err = s.initialize(*legacy, *demo); err != nil {
		log.Fatal(err)
	}
	if *demo {
		var realAccounts int
		if err = s.db.QueryRow("SELECT count(*) FROM google_accounts WHERE mode='google'").Scan(&realAccounts); err != nil {
			log.Fatal(err)
		}
		if realAccounts > 0 {
			log.Fatal("This database contains private Google connections; start it without --demo.")
		}
	}
	a := &application{store: s, assets: appDir, prefix: strings.TrimRight(*prefix, "/"), googleClientID: *google, demo: *demo}
	a.googleSecret = os.Getenv("GOOGLE_CLIENT_SECRET")
	a.googleRedirect = os.Getenv("GOOGLE_REDIRECT_URI")
	a.googleKey = os.Getenv("GOOGLE_TOKEN_KEY")
	if a.googleKey != "" {
		if _, err := a.credentialCipher(); err != nil {
			log.Fatal(err)
		}
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go a.pollGoogle(ctx)
	listen := *addr
	if listen == "" {
		listen = net.JoinHostPort("127.0.0.1", *port)
	}
	listener, err := net.Listen("tcp", listen)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Calendar on http://%s%s/\n", listener.Addr().String(), a.prefix)
	server := &http.Server{Handler: a, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
	}()
	// Serve returns ErrServerClosed after a shutdown; the deferred db.Close then runs.
	if err = server.Serve(listener); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Print(err)
		return
	}
}

func flagWasSet(name string) bool {
	found := false
	flag.Visit(func(f *flag.Flag) {
		if f.Name == name {
			found = true
		}
	})
	return found
}
