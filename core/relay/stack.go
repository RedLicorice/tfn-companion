package relay

import (
	"context"
	"net/netip"
	"sync"
	"sync/atomic"

	"github.com/RedLicorice/thinG-companion/core/internal/linkstack"
	"github.com/RedLicorice/thinG-companion/core/policy"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
)

var (
	phoneAddr  = netip.MustParsePrefix("10.77.0.1/30")
	pebbleAddr = netip.MustParseAddr("10.77.0.2")
)

// netStack is the phone's end of the link: it terminates every pebble flow.
type netStack struct {
	cfg    Config
	link   *linkstack.Link
	policy atomic.Pointer[policy.Policy]
	ctx    context.Context
	cancel context.CancelFunc

	mu      sync.Mutex // guards closing against flows.Add
	closing bool
	flows   sync.WaitGroup
}

// newNetStack starts the netstack; out receives every packet for the pebble.
func newNetStack(cfg Config, out func(pkt []byte)) (*netStack, error) {
	link, err := linkstack.New(linkstack.Options{Addr: phoneAddr, Forwarding: true}, out)
	if err != nil {
		return nil, err
	}
	n := &netStack{cfg: cfg, link: link}
	n.policy.Store(cfg.Policy)
	n.ctx, n.cancel = context.WithCancel(context.Background())
	fwd := tcp.NewForwarder(link.Stack, 0, 1024, n.handleTCP)
	link.Stack.SetTransportProtocolHandler(tcp.ProtocolNumber, fwd.HandlePacket)
	link.Stack.SetTransportProtocolHandler(udp.ProtocolNumber, udp.NewForwarder(link.Stack, n.handleUDP).HandlePacket)
	return n, nil
}

func (n *netStack) inject(pkt []byte) { n.link.Inject(pkt) }

// allowed applies the current reach policy.
func (n *netStack) allowed(a netip.Addr) bool { return n.policy.Load().Allowed(a) }

// goFlow runs f as a tracked flow goroutine; false once closing (f does not run).
func (n *netStack) goFlow(f func()) bool {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.closing {
		return false
	}
	n.flows.Add(1)
	go func() {
		defer n.flows.Done()
		f()
	}()
	return true
}

// close ends every flow and the stack.
func (n *netStack) close() {
	n.mu.Lock()
	n.closing = true
	n.mu.Unlock()
	n.cancel()
	n.flows.Wait()
	n.link.Close()
}
