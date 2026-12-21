package relay

import (
	"context"
	"errors"
	"net"
	"net/netip"

	"github.com/RedLicorice/tfn-companion/core/internal/linkstack"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
)

// dialPebble opens a TCP connection from the phone to the pebble's port, inside the netstack.
func (n *netStack) dialPebble(ctx context.Context, port uint16) (net.Conn, error) {
	return gonet.DialContextTCP(ctx, n.link.Stack, linkstack.FullAddr(netip.AddrPortFrom(pebbleAddr, port)), ipv4.ProtocolNumber)
}

// serveProxy pipes every connection accepted on ln to the pebble's port, until ln closes.
func (n *netStack) serveProxy(ln net.Listener, port uint16) error {
	for {
		c, err := ln.Accept()
		if errors.Is(err, net.ErrClosed) {
			return nil
		}
		if err != nil {
			return err
		}
		n.flows.Add(1)
		go func() {
			defer n.flows.Done()
			ctx, cancel := context.WithTimeout(n.ctx, n.cfg.DialTimeout)
			pc, err := n.dialPebble(ctx, port)
			cancel()
			if err != nil {
				c.Close()
				return
			}
			pipe(n.ctx, c, pc)
		}()
	}
}
