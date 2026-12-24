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
	assets := flag.String("assets", "", "serve index.html and main.js from this directory instead of the binary")
	dbFile := flag.String("db", os.Getenv("CALENDAR_DB"), "SQLite path (default data/calendar.sqlite)")
	legacy := flag.String("import-json", os.Getenv("CALENDAR_DATA"), "legacy JSON imported once into a new database")
	prefix := flag.String("prefix", "", "HTTP mount prefix, for example /calendar-app")
	demo := flag.Bool("demo", false, "seed and enable demo identities")
	google := flag.String("google-client-id", os.Getenv("GOOGLE_CLIENT_ID"), "optional Google import client id")
	clockFlag := flag.String("clock", "", "demo only: start the server clock at an RFC 3339 instant or a date (00:00 Europe/Oslo)")
	simulate := flag.Bool("simulate", false, "demo only: let colleagues invite, answer, move meetings and book rooms now and then")
	simulateEvery := flag.Duration("simulate-interval", 20*time.Second, "time between two simulated events")
	sizeFlag := flag.String("seed-size", "standard", "demo seed size: small, standard or full")
	flag.Parse()
	if _, ok := seedSizes[*sizeFlag]; !ok {
		fmt.Fprintln(os.Stderr, "calendar: --seed-size must be small, standard or full")
		os.Exit(2)
	}
	if *simulateEvery < 100*time.Millisecond {
		fmt.Fprintln(os.Stderr, "calendar: --simulate-interval must be at least 100ms")
		os.Exit(2)
	}
	now, err := resolveClock(*clockFlag, *demo, time.Now())
	if err != nil {
		fmt.Fprintln(os.Stderr, "calendar:", err)
		os.Exit(2)
	}
	appDir, err := filepath.Abs(*assets) // without --assets the working directory, for the database
	if err != nil {
		log.Fatal(err)
	}
	if *assets != "" {
		*assets = appDir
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
	s.clock = now
	s.seedSize = *sizeFlag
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
	a := &application{store: s, assets: *assets, prefix: strings.TrimRight(*prefix, "/"), googleClientID: *google, demo: *demo, now: now}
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
	pollerDone := make(chan struct{})
	go func() {
		defer close(pollerDone)
		a.pollGoogle(ctx)
	}()
	remindersDone := make(chan struct{})
	go func() {
		defer close(remindersDone)
		a.runReminders(ctx)
	}()
	tickerDone := make(chan struct{})
	go func() {
		defer close(tickerDone)
		if *demo && *simulate {
			a.runTicker(ctx, *simulateEvery)
		}
	}()
	listen := *addr
	if listen == "" {
		listen = net.JoinHostPort("127.0.0.1", *port)
	}
	listener, err := net.Listen("tcp", listen)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Calendar on http://%s%s/\n", listener.Addr().String(), a.prefix)
	fmt.Printf("Northstar ready at http://%s\n", listener.Addr().String())
	server := &http.Server{Handler: a, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
	serverDone := make(chan struct{})
	go func() {
		defer close(serverDone)
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
	}()
	// Serve returns ErrServerClosed as soon as a shutdown starts, so wait for the
	// in-flight requests (serverDone) and for the poller's in-flight job (it stops
	// with ctx) before the deferred db.Close runs.
	err = server.Serve(listener)
	stop()
	<-serverDone
	<-pollerDone
	<-remindersDone
	<-tickerDone
	if err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Print(err)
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
