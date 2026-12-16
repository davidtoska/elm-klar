package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net"
	"os"
	"os/signal"
	"strconv"
	"time"
)

func main() {
	host := flag.String("host", "127.0.0.1", "Loopback address to listen on")
	port := flag.Int("port", 8807, "Port to listen on; 0 picks a free port")
	database := flag.String("db", "data/campus.sqlite", "SQLite file (never reset by startup)")
	publicDir := flag.String("public", "", "Directory with the built client; empty means the embedded files")
	demo := flag.Bool("demo", false, "Seed an empty database with the demo school and enable the demo users")
	seedSize := flag.String("seed-size", "full", "small or full")
	simulate := flag.Bool("simulate", false, "Simulated activity: registers are taken as the school day goes (needs --demo)")
	every := flag.Duration("simulate-interval", 8*time.Second, "Time between simulated events")
	clockFlag := flag.String("clock", "", "Start the server clock at this RFC 3339 time (needs --demo)")
	stopped := flag.Bool("clock-stopped", false, "Keep the --clock instant fixed instead of letting it run (browser tests)")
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
	if *stopped && *clockFlag != "" {
		now = stoppedClock(now)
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
	server, err := newServer(*database, now, *demo, *publicDir)
	if err != nil {
		log.Fatal(err)
	}
	defer server.app.Close()
	if *demo {
		if err = seedDemo(server.store, schoolToday(now()), size); err != nil {
			log.Fatal(err)
		}
	}
	if *simulate && *demo {
		ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
		defer stop()
		go server.runTicker(ctx, *every, uint64(time.Now().UnixNano()))
	}
	listener, err := net.Listen("tcp", net.JoinHostPort(*host, strconv.Itoa(*port)))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Campus ready at http://%s\n", listener.Addr())
	if err = server.app.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
