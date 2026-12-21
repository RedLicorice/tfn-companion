// Package pebbletest is a fake pebble for tests: a gVisor stack at 10.77.0.2 behind BLE NET.
package pebbletest

import (
	"context"
	"net"
	"net/netip"
	"testing"

	"github.com/RedLicorice/tfn-companion/core/internal/linkstack"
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
