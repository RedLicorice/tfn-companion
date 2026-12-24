package relay

import (
	"context"
	"errors"
	"net"
	"net/netip"

	"github.com/RedLicorice/thinG-companion/core/internal/linkstack"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
)

// dialPebble opens a TCP connection from the phone to the pebble's port, inside the netstack.
func (n *netStack) dialPebble(ctx context.Context, port uint16) (net.Conn, error) {
	return gonet.DialContextTCP(ctx, n.link.Stack, linkstack.FullAddr(netip.AddrPortFrom(pebbleAddr, port)), ipv4.ProtocolNumber)
}

// firstBytes waits for what c says first.
func firstBytes(ctx context.Context, c net.Conn) ([]byte, error) {
	stop := context.AfterFunc(ctx, func() { c.Close() })
	defer stop()
	b := make([]byte, 4096)
	k, err := c.Read(b)
	return b[:k], err
}

// serveProxy pipes every connection accepted on ln to the pebble's port, until ln closes. HTTP clients speak first, so
// the pebble hears of a connection only with its first bytes: silent ones cost no Bluetooth traffic.
func (n *netStack) serveProxy(ln net.Listener, port uint16) error {
	for {
		c, err := ln.Accept()
		if errors.Is(err, net.ErrClosed) {
			return nil
		}
		if err != nil {
			return err
		}
		ok := n.goFlow(func() {
			first, err := firstBytes(n.ctx, c)
			if err != nil {
				c.Close()
				return
			}
			ctx, cancel := context.WithTimeout(n.ctx, n.cfg.DialTimeout)
			pc, err := n.dialPebble(ctx, port)
			cancel()
			if err != nil {
				c.Close()
				return
			}
			if _, err := pc.Write(first); err != nil {
				c.Close()
				pc.Close()
				return
			}
			pipe(n.ctx, c, pc)
		})
		if !ok {
			c.Close()
		}
	}
}
