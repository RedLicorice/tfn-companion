package relay

import (
	"bytes"
	"context"
	"io"
	"net"
	"sync"
	"testing"
	"time"

	"github.com/RedLicorice/thinG-companion/core/relay/pebbletest"
	"github.com/RedLicorice/thinG-companion/core/wire"
	"go.uber.org/goleak"
)

// drain decodes everything queued in r.
func drain(t *testing.T, r *Relay) []wire.Frame {
	t.Helper()
	var d wire.Decoder
	var out []wire.Frame
	for b := r.Next(244); b != nil; b = r.Next(244) {
		d.Write(b, func(f wire.Frame) error {
			out = append(out, wire.Frame{Type: f.Type, Payload: append([]byte(nil), f.Payload...)})
			return nil
		})
	}
	return out
}

func newRelay(t *testing.T, cfg Config) *Relay {
	t.Helper()
	r, err := New(cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(r.Stop)
	return r
}

func frame(typ uint8, payload []byte) []byte {
	return wire.Append(nil, wire.Frame{Type: typ, Payload: payload})
}

func TestHandshake(t *testing.T) {
	var mu sync.Mutex
	var reasons []string
	r := newRelay(t, Config{OnClosed: func(s string) { mu.Lock(); reasons = append(reasons, s); mu.Unlock() }})
	r.Start()
	if f := drain(t, r); len(f) != 1 || f[0].Type != wire.TypeHello || f[0].Payload[0] != wire.Version {
		t.Fatalf("first frames %v, want HELLO v1", f)
	}
	r.Receive(frame(wire.TypeHello, wire.Hello{Version: 2}.Payload()))
	if f := drain(t, r); len(f) != 1 || f[0].Type != wire.TypeBye {
		t.Fatalf("after bad version got %v, want BYE", f)
	}
	mu.Lock()
	defer mu.Unlock()
	if len(reasons) != 1 || reasons[0] != "version" {
		t.Fatalf("OnClosed %v, want [version]", reasons)
	}
	if err := r.Receive(frame(wire.TypeHello, wire.Hello{Version: 1}.Payload())); err != ErrClosed {
		t.Fatalf("Receive after close: %v, want ErrClosed", err)
	}
}

func TestSetActive(t *testing.T) {
	r := newRelay(t, Config{})
	r.Start()
	r.SetActive(true)
	r.SetActive(false)
	f := drain(t, r)
	if len(f) != 3 || f[0].Type != wire.TypeHello || f[1].Type != wire.TypeActive || f[1].Payload[0] != 1 ||
		f[2].Type != wire.TypeActive || f[2].Payload[0] != 0 {
		t.Fatalf("frames %v, want HELLO, ACTIVE 1, ACTIVE 0", f)
	}
}

func TestProtocolErrorCloses(t *testing.T) {
	var reason string
	r := newRelay(t, Config{OnClosed: func(s string) { reason = s }})
	if err := r.Receive(frame(wire.TypeState, nil)); err == nil || reason != "protocol" {
		t.Fatalf("bad STATE: err %v reason %q, want protocol", err, reason)
	}
}

func TestPeerByeCloses(t *testing.T) {
	var reason string
	r := newRelay(t, Config{OnClosed: func(s string) { reason = s }})
	r.Receive(frame(wire.TypeBye, nil))
	if reason != "bye" {
		t.Fatalf("reason %q, want bye", reason)
	}
	if f := drain(t, r); len(f) != 0 {
		t.Fatalf("answered a BYE with %v", f)
	}
}

func TestIPBeforeHelloDropped(t *testing.T) {
	dialed := make(chan struct{}, 2)
	r := newRelay(t, Config{Dial: func(context.Context, string, string) (net.Conn, error) {
		dialed <- struct{}{}
		return nil, io.EOF
	}})
	pkts := make(chan []byte, 16)
	p := pebbletest.New(t, func(pkt []byte) { pkts <- pkt })
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	go p.DialTCP(ctx, "192.0.2.10:80")
	r.Receive(frame(wire.TypeIP, <-pkts)) // the SYN, before any HELLO
	select {
	case <-dialed:
		t.Fatal("IP frame before HELLO reached the forwarder")
	case <-time.After(200 * time.Millisecond):
	}
}

func TestStateEvent(t *testing.T) {
	got := make(chan wire.State, 1)
	r := newRelay(t, Config{OnState: func(s wire.State) { got <- s }})
	r.Receive(frame(wire.TypeState, wire.State{WiFiIP: true, AppID: "MINERVA"}.Payload()))
	if s := <-got; s != (wire.State{WiFiIP: true, AppID: "MINERVA"}) {
		t.Fatalf("got %+v", s)
	}
}

// framedPair connects a Relay and a framed fake pebble, as the iPhone and the pebble over BLE NET.
func framedPair(t *testing.T, cfg Config) (*Relay, *pebbletest.Framed) {
	t.Helper()
	var fp *pebbletest.Framed
	cfg.OnWake = func() { fp.Wake() }
	r := newRelay(t, cfg)
	fp = pebbletest.NewFramed(t, r)
	r.Start()
	return r, fp
}

func TestEndToEndTCP(t *testing.T) {
	dial := localServer(t, func(c net.Conn) { io.Copy(c, c) })
	_, fp := framedPair(t, Config{Dial: dial})
	c, err := fp.DialTCP(dialCtx(t), "192.0.2.10:80")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	data := bytes.Repeat([]byte("frames"), 100*1024/6)
	go c.Write(data)
	got := make([]byte, len(data))
	if _, err := io.ReadFull(c, got); err != nil || !bytes.Equal(got, data) {
		t.Fatalf("echo through frames: %v", err)
	}
}

func TestStopLeaksNothing(t *testing.T) {
	dial := localServer(t, func(c net.Conn) { io.Copy(c, c) })
	r, fp := framedPair(t, Config{Dial: dial})
	opts := goleak.IgnoreCurrent()
	c, err := fp.DialTCP(dialCtx(t), "192.0.2.10:80")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.Write([]byte("x"))
	io.ReadFull(c, make([]byte, 1))
	u, err := fp.DialUDP("192.0.2.20:9")
	if err != nil {
		t.Fatal(err)
	}
	defer u.Close()
	u.Write([]byte("x"))
	r.Stop()
	fp.Sync()
	if last := fp.LastType(); last != wire.TypeBye {
		t.Fatalf("last frame type %d, want BYE", last)
	}
	goleak.VerifyNone(t, opts)
}

// Callbacks may call back into the relay (Swift's Closed handler calls Stop).
func TestCallbacksMayReenter(t *testing.T) {
	for name, input := range map[string][]byte{
		"bye":      frame(wire.TypeBye, nil),
		"protocol": frame(wire.TypeState, nil),
		"version":  frame(wire.TypeHello, wire.Hello{Version: 9}.Payload()),
	} {
		var r *Relay
		done := make(chan struct{})
		r = newRelay(t, Config{
			OnWake:   func() { r.Next(244) },
			OnClosed: func(string) { r.Stop(); r.Receive(nil) },
		})
		go func() { r.Receive(input); r.Stop(); close(done) }()
		select {
		case <-done:
		case <-time.After(5 * time.Second):
			t.Fatalf("%s: deadlock when callbacks re-enter the relay", name)
		}
	}
}
