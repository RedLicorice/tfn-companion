package relay

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net"
	"sync/atomic"
	"testing"
	"time"

	"github.com/RedLicorice/thinG-companion/core/policy"
	"github.com/RedLicorice/thinG-companion/core/relay/pebbletest"
)

// newPair wires a phone netstack to a fake pebble, packet to packet.
func newPair(t *testing.T, cfg Config) (*netStack, *pebbletest.Pebble) {
	t.Helper()
	var phone atomic.Pointer[netStack]
	p := pebbletest.New(t, func(pkt []byte) { phone.Load().inject(pkt) })
	n, err := newNetStack(cfg.withDefaults(), p.Inject)
	if err != nil {
		t.Fatal(err)
	}
	phone.Store(n)
	t.Cleanup(n.close)
	return n, p
}

// localServer serves each connection with handle on 127.0.0.1 and returns a Dial that always reaches it.
func localServer(t *testing.T, handle func(net.Conn)) func(context.Context, string, string) (net.Conn, error) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() { defer c.Close(); handle(c) }()
		}
	}()
	return func(ctx context.Context, network, _ string) (net.Conn, error) {
		var d net.Dialer
		return d.DialContext(ctx, network, ln.Addr().String())
	}
}

func dialCtx(t *testing.T) context.Context {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	t.Cleanup(cancel)
	return ctx
}

func TestTCPEcho(t *testing.T) {
	dial := localServer(t, func(c net.Conn) { io.Copy(c, c) })
	_, p := newPair(t, Config{Dial: dial})
	c, err := p.DialTCP(dialCtx(t), "192.0.2.10:80")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	data := bytes.Repeat([]byte("pebble!"), 200*1024/7)
	go c.Write(data)
	got := make([]byte, len(data))
	if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, data) {
		t.Fatalf("echo mismatch: %v", err)
	}
}

func TestTCPRefusedGetsRST(t *testing.T) {
	_, p := newPair(t, Config{Dial: func(context.Context, string, string) (net.Conn, error) {
		return nil, errors.New("refused")
	}})
	start := time.Now()
	if _, err := p.DialTCP(dialCtx(t), "192.0.2.10:80"); err == nil {
		t.Fatal("dial succeeded, want refused")
	}
	if d := time.Since(start); d > time.Second {
		t.Fatalf("refusal took %v", d)
	}
}

func TestTCPPolicyBlocks(t *testing.T) {
	var dialed atomic.Bool
	_, p := newPair(t, Config{
		Policy: &policy.Policy{Reach: policy.Reach{Internet: true}},
		Dial: func(context.Context, string, string) (net.Conn, error) {
			dialed.Store(true)
			return nil, errors.New("unreachable")
		},
	})
	if _, err := p.DialTCP(dialCtx(t), "192.168.1.10:80"); err == nil {
		t.Fatal("dial to LAN succeeded with LAN off")
	}
	if dialed.Load() {
		t.Fatal("Dial was called for a blocked destination")
	}
}

func TestTCPHalfClose(t *testing.T) {
	dial := localServer(t, func(c net.Conn) {
		io.Copy(io.Discard, c)
		c.Write([]byte("done"))
	})
	_, p := newPair(t, Config{Dial: dial})
	c, err := p.DialTCP(dialCtx(t), "192.0.2.10:80")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.Write([]byte("request"))
	c.(interface{ CloseWrite() error }).CloseWrite()
	got, err := io.ReadAll(c)
	if err != nil || string(got) != "done" {
		t.Fatalf("got %q %v, want done", got, err)
	}
}
