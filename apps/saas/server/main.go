package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/davidtoska/elm-klar/klar-go/platform"
	"klar-saas/public"
)

func buildServer(dataDir string, files fs.FS, demo, cookieSecure bool, nowFn func() time.Time) (*platform.Platform, http.Handler, error) {
	p, err := platform.Open(platform.Config{
		DataDir:      dataDir,
		Files:        files,
		CookieSecure: cookieSecure,
		Now:          nowFn,
	})
	if err != nil {
		return nil, nil, err
	}
	if err := mountInvoices(p); err != nil {
		_ = p.Close()
		return nil, nil, err
	}

	var demoData demoInfo
	if demo {
		demoData, err = seedDemo(p)
		if err != nil {
			_ = p.Close()
			return nil, nil, err
		}
	}

	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet && r.URL.Path == "/api/demo-info" {
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Header().Set("Cache-Control", "no-store")
			w.Header().Set("X-Content-Type-Options", "nosniff")
			w.Header().Set("X-Frame-Options", "DENY")
			w.Header().Set("Referrer-Policy", "strict-origin-when-cross-origin")
			w.Header().Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self' data:; object-src 'none'; frame-ancestors 'none'; base-uri 'self'")
			if cookieSecure {
				w.Header().Set("Strict-Transport-Security", "max-age=63072000; includeSubDomains")
			}
			if !demo {
				_ = json.NewEncoder(w).Encode(map[string]any{"enabled": false, "users": []any{}, "staff": []any{}})
				return
			}
			now := p.Now()
			type staffWithCode struct {
				Email    string `json:"email"`
				Name     string `json:"name"`
				Password string `json:"password"`
				Role     string `json:"role"`
				Code     string `json:"code"`
			}
			staffOut := make([]staffWithCode, 0, len(demoData.Staff))
			for _, st := range demoData.Staff {
				sec := staffSecretForEmail(p.DB(), st.Email)
				if sec == "" {
					sec = st.Secret
				}
				code, _ := platform.TOTPCode(sec, now)
				staffOut = append(staffOut, staffWithCode{
					Email:    st.Email,
					Name:     st.Name,
					Password: st.Password,
					Role:     st.Role,
					Code:     code,
				})
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"enabled": true,
				"users":   demoData.Users,
				"staff":   staffOut,
			})
			return
		}
		p.ServeHTTP(w, r)
	})
	return p, handler, nil
}

func main() {
	defaultCookieSecure := os.Getenv("KLAR_COOKIE_SECURE") == "1" || strings.EqualFold(os.Getenv("KLAR_COOKIE_SECURE"), "true")
	addr := flag.String("addr", "127.0.0.1:8094", "listen address")
	dataDir := flag.String("data", "data", "data directory")
	demo := flag.Bool("demo", false, "seed demo tenants, users, staff, and sample invoices")
	cookieSecure := flag.Bool("cookie-secure", defaultCookieSecure, "set Secure attribute on cookies and HSTS header (use behind HTTPS)")
	publicDir := flag.String("public", "", "serve client files from directory instead of embedded assets")
	flag.Parse()

	files := fs.FS(public.Files)
	if *publicDir != "" {
		files = os.DirFS(*publicDir)
	}

	p, handler, err := buildServer(*dataDir, files, *demo, *cookieSecure, nil)
	if err != nil {
		log.Fatal(err)
	}
	defer p.Close()

	ln, err := net.Listen("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("Klar SaaS ready at http://%s\n", ln.Addr().String())
	_ = os.Stdout.Sync()

	srv := &http.Server{
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	drained := make(chan struct{})
	go func() {
		defer close(drained)
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = srv.Shutdown(shutdown)
	}()
	if err := srv.Serve(ln); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
	stop()
	<-drained
}
