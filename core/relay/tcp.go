package relay

import (
	"context"
	"io"
	"net"
	"sync"

	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/waiter"
)

// handleTCP is called for each SYN from the pebble. The real dial happens first, so a refused or
// unreachable destination answers the pebble with a RST instead of an accepted, dead connection.
func (n *netStack) handleTCP(req *tcp.ForwarderRequest) {
	dst := req.ID().Local
	if !n.allowed(dst.Addr()) {
		req.Complete(true)
		return
	}
	ok := n.goFlow(func() {
		ctx, cancel := context.WithTimeout(n.ctx, n.cfg.DialTimeout)
		real, err := n.cfg.Dial(ctx, "tcp", dst.String())
		cancel()
		if err != nil {
			req.Complete(true)
			return
		}
		var wq waiter.Queue
		ep, terr := req.CreateEndpoint(&wq)
		if terr != nil {
			req.Complete(true)
			real.Close()
			return
		}
		req.Complete(false)
		pipe(n.ctx, gonet.NewTCPConn(&wq, ep), real)
	})
	if !ok {
		req.Complete(true)
	}
}

// pipe copies both ways until both directions end or ctx is cancelled, then closes both.
// A clean EOF half-closes the other side; an error closes everything.
func pipe(ctx context.Context, a, b net.Conn) {
	stop := context.AfterFunc(ctx, func() { a.Close(); b.Close() })
	defer stop()
	var wg sync.WaitGroup
	cp := func(dst, src net.Conn) {
		defer wg.Done()
		if _, err := io.Copy(dst, src); err != nil {
			a.Close()
			b.Close()
			return
		}
		if cw, ok := dst.(interface{ CloseWrite() error }); ok {
			cw.CloseWrite()
		} else {
			dst.Close()
		}
	}
	wg.Add(2)
	go cp(a, b)
	go cp(b, a)
	wg.Wait()
	a.Close()
	b.Close()
}
