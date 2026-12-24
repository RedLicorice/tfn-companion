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

// A connection that says nothing (a check of the port, a browser's spare one) must not cost Bluetooth traffic.
func TestProxyDialsThePebbleOnlyForData(t *testing.T) {
	n, p := newPair(t, Config{})
	accepted := make(chan net.Conn, 2)
	pl := p.ListenTCP(t, 80)
	go func() {
		for {
			c, err := pl.Accept()
			if err != nil {
				return
			}
			accepted <- c
		}
	}()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	go n.serveProxy(ln, 80)
	silent, err := net.Dial("tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer silent.Close()
	talks, err := net.Dial("tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer talks.Close()
	talks.Write([]byte("hello"))
	c := <-accepted
	defer c.Close()
	got := make([]byte, 5)
	if _, err := io.ReadFull(c, got); err != nil || string(got) != "hello" {
		t.Fatalf("got %q %v", got, err)
	}
	if len(accepted) != 0 {
		t.Fatal("the silent connection reached the pebble")
	}
}
