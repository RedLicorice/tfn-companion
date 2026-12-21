package relay

import (
	"context"
	"net"
	"net/netip"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
	"gvisor.dev/gvisor/pkg/waiter"
)

var dnsAddr = netip.AddrPortFrom(phoneAddr.Addr(), 53)

// handleUDP is called for the first datagram of each pebble UDP flow. Refused destinations are
// dropped (no ICMP in v1).
func (n *netStack) handleUDP(req *udp.ForwarderRequest) bool {
	dst := req.ID().Local
	isDNS := dst == dnsAddr
	if !isDNS && !n.allowed(dst.Addr()) {
		return true
	}
	var wq waiter.Queue
	ep, terr := req.CreateEndpoint(&wq)
	if terr != nil {
		return true
	}
	pc := gonet.NewUDPConn(&wq, ep)
	n.flows.Add(1)
	go func() {
		defer n.flows.Done()
		if isDNS {
			n.serveDNS(pc)
			return
		}
		ctx, cancel := context.WithTimeout(n.ctx, n.cfg.DialTimeout)
		real, err := n.cfg.Dial(ctx, "udp", dst.String())
		cancel()
		if err != nil {
			pc.Close()
			return
		}
		pipeUDP(n.ctx, pc, real, n.cfg.UDPIdle)
	}()
	return true
}

// pipeUDP copies datagrams both ways. Each datagram re-arms both read deadlines (one-shot timers),
// so the flow ends after idle without a packet either way, or when ctx ends.
func pipeUDP(ctx context.Context, a, b net.Conn, idle time.Duration) {
	stop := context.AfterFunc(ctx, func() { a.Close(); b.Close() })
	defer stop()
	touch := func() {
		d := time.Now().Add(idle)
		a.SetReadDeadline(d)
		b.SetReadDeadline(d)
	}
	touch()
	done := make(chan struct{}, 2)
	cp := func(dst, src net.Conn) {
		defer func() { a.Close(); b.Close(); done <- struct{}{} }()
		buf := make([]byte, 64<<10)
		for {
			k, err := src.Read(buf)
			if err != nil {
				return
			}
			touch()
			if _, err := dst.Write(buf[:k]); err != nil {
				return
			}
		}
	}
	go cp(a, b)
	go cp(b, a)
	<-done
	<-done
}
