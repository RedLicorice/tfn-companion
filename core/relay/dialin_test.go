package relay

import (
	"io"
	"net"
	"net/http"
	"testing"
)

func TestDialPebble(t *testing.T) {
	n, p := newPair(t, Config{})
	ln := p.ListenTCP(t, 80)
	go func() {
		c, err := ln.Accept()
		if err == nil {
			c.Write([]byte("hello"))
			c.Close()
		}
	}()
	c, err := n.dialPebble(dialCtx(t), 80)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	got, err := io.ReadAll(c)
	if err != nil || string(got) != "hello" {
		t.Fatalf("got %q %v", got, err)
	}
}

func TestProxy(t *testing.T) {
	n, p := newPair(t, Config{})
	srv := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, "id:"+r.URL.Path)
	})}
	go srv.Serve(p.ListenTCP(t, 80))
	t.Cleanup(func() { srv.Close() })

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- n.serveProxy(ln, 80) }()
	resp, err := http.Get("http://" + ln.Addr().String() + "/api/id")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != 200 || string(body) != "id:/api/id" {
		t.Fatalf("got %d %q", resp.StatusCode, body)
	}
	ln.Close()
	if err := <-done; err != nil {
		t.Fatalf("serveProxy after close: %v", err)
	}
}
