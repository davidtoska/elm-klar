package main

import (
	"context"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// serve answers on the listener until an interrupt or a termination signal, then lets the
// requests under way finish. The handler is the Server, whose ServeHTTP is in front of klar's:
// it sets the stored language and adds changedFields and failures to the refusals.
// KLAR-GO GAP: App.Serve takes no wrapping handler, and it skips one without a word.
func (s *Server) serve(l net.Listener) error {
	server := &http.Server{Handler: s, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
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
	if err := server.Serve(l); err != nil && err != http.ErrServerClosed {
		return err
	}
	stop()
	<-drained
	return nil
}
