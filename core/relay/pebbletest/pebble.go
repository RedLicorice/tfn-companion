// Package pebbletest is a fake pebble for tests: a gVisor stack at 10.77.0.2 behind BLE NET.
package pebbletest

import (
	"context"
	"net"
	"net/netip"
	"sync"
	"testing"

	"github.com/RedLicorice/thinG-companion/core/internal/linkstack"
	"github.com/RedLicorice/thinG-companion/core/wire"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
)

var (
	// Addr is the pebble's address on the link.
	Addr = netip.MustParsePrefix("10.77.0.2/30")
	// Gateway is the phone's address on the link.
	Gateway = netip.MustParseAddr("10.77.0.1")
)

// Pebble is the fake pebble.
type Pebble struct {
	link *linkstack.Link
	sent chan []byte
	done chan struct{}
}

// New starts a fake pebble whose outgoing packets reach toPhone on their own goroutine
// (one asynchronous hop, so two stacks wired together never re-enter each other).
func New(t testing.TB, toPhone func(pkt []byte)) *Pebble {
	t.Helper()
	p := &Pebble{sent: make(chan []byte, 1024), done: make(chan struct{})}
	link, err := linkstack.New(linkstack.Options{Addr: Addr, Gateway: Gateway}, func(pkt []byte) { p.sent <- pkt })
	if err != nil {
		t.Fatal(err)
	}
	p.link = link
	go func() {
		defer close(p.done)
		for pkt := range p.sent {
			toPhone(pkt)
		}
	}()
	t.Cleanup(func() {
		link.Close()
		close(p.sent)
		<-p.done
	})
	return p
}

// Inject delivers a packet from the phone to the pebble.
func (p *Pebble) Inject(pkt []byte) { p.link.Inject(pkt) }

// DialTCP opens a TCP connection from the pebble to addr ("ip:port").
func (p *Pebble) DialTCP(ctx context.Context, addr string) (net.Conn, error) {
	ap, err := netip.ParseAddrPort(addr)
	if err != nil {
		return nil, err
	}
	return gonet.DialContextTCP(ctx, p.link.Stack, linkstack.FullAddr(ap), ipv4.ProtocolNumber)
}

// DialUDP opens a UDP socket from the pebble to addr ("ip:port").
func (p *Pebble) DialUDP(addr string) (net.Conn, error) {
	ap, err := netip.ParseAddrPort(addr)
	if err != nil {
		return nil, err
	}
	raddr := linkstack.FullAddr(ap)
	return gonet.DialUDP(p.link.Stack, nil, &raddr, ipv4.ProtocolNumber)
}

// ListenTCP listens on the pebble's address.
func (p *Pebble) ListenTCP(t testing.TB, port uint16) net.Listener {
	t.Helper()
	ln, err := gonet.ListenTCP(p.link.Stack, linkstack.FullAddr(netip.AddrPortFrom(Addr.Addr(), port)), ipv4.ProtocolNumber)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	return ln
}

// Phone is the relay as the pebble sees it over BLE NET (implemented by relay.Relay).
type Phone interface {
	Receive(p []byte) error
	Next(max int) []byte
}

// ChunkSize is the size of one simulated Bluetooth write or notification.
const ChunkSize = 244

// Framed is a fake pebble that speaks BLE NET frames to a Phone, like the firmware would.
type Framed struct {
	*Pebble
	phone Phone
	wake  chan struct{}

	mu   sync.Mutex // serializes drains: one reader of the phone's stream, in order
	dec  wire.Decoder
	last uint8
}

// NewFramed starts a framed fake pebble and sends its HELLO. Call Wake from the phone's OnWake.
func NewFramed(t testing.TB, phone Phone) *Framed {
	t.Helper()
	f := &Framed{phone: phone, wake: make(chan struct{}, 1), last: 0xff}
	f.Pebble = New(t, func(pkt []byte) { f.send(wire.Frame{Type: wire.TypeIP, Payload: pkt}) })
	f.send(wire.Frame{Type: wire.TypeHello, Payload: wire.Hello{Version: wire.Version}.Payload()})
	stop, done := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(done)
		for {
			select {
			case <-f.wake:
				f.Sync()
			case <-stop:
				return
			}
		}
	}()
	t.Cleanup(func() { close(stop); <-done })
	return f
}

// send writes one frame to the phone in Bluetooth-sized chunks.
func (f *Framed) send(fr wire.Frame) {
	b := wire.Append(nil, fr)
	for len(b) > 0 {
		n := min(ChunkSize, len(b))
		f.phone.Receive(b[:n])
		b = b[n:]
	}
}

// Wake tells the pebble the phone has bytes to send (the phone's OnWake). It never blocks.
func (f *Framed) Wake() {
	select {
	case f.wake <- struct{}{}:
	default:
	}
}

// Sync reads everything the phone has queued and delivers it to the pebble.
func (f *Framed) Sync() {
	f.mu.Lock()
	defer f.mu.Unlock()
	for b := f.phone.Next(ChunkSize); b != nil; b = f.phone.Next(ChunkSize) {
		f.dec.Write(b, func(fr wire.Frame) error {
			f.last = fr.Type
			if fr.Type == wire.TypeIP {
				f.Inject(fr.Payload)
			}
			return nil
		})
	}
}

// LastType is the type of the last frame received from the phone (0xff for none).
func (f *Framed) LastType() uint8 {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.last
}
