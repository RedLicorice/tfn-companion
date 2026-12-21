package relay

import (
	"context"
	"errors"
	"net"
	"sync"

	"github.com/RedLicorice/tfn-companion/core/policy"
	"github.com/RedLicorice/tfn-companion/core/wire"
)

// ErrClosed is returned by Receive once the relay has stopped.
var ErrClosed = errors.New("relay: closed")

// errStop ends decoding after a frame that closed the relay.
var errStop = errors.New("relay: stop")

// Relay is the phone end of BLE NET. The platform feeds it the bytes of the BLE NET tx
// notifications (Receive) and writes what Next returns to BLE NET rx whenever Bluetooth can take
// more, starting when OnWake fires.
type Relay struct {
	cfg Config
	ns  *netStack

	mu     sync.Mutex // guards q and closed
	q      queue
	closed bool

	recvMu    sync.Mutex // serializes Receive: one decoder, one stream
	dec       wire.Decoder
	peerHello bool

	closeOnce sync.Once
}

// New creates a stopped relay; call Start to send HELLO.
func New(cfg Config) (*Relay, error) {
	cfg = cfg.withDefaults()
	r := &Relay{cfg: cfg, q: queue{cap: cfg.QueueBytes}}
	ns, err := newNetStack(cfg, func(pkt []byte) { r.push(wire.Frame{Type: wire.TypeIP, Payload: pkt}, false) })
	if err != nil {
		return nil, err
	}
	r.ns = ns
	return r, nil
}

// push queues f and fires OnWake when the queue was empty. After close only a final BYE passes.
func (r *Relay) push(f wire.Frame, final bool) {
	r.mu.Lock()
	if r.closed && !final {
		r.mu.Unlock()
		return
	}
	wasEmpty := r.q.empty()
	ok := r.q.push(f)
	r.mu.Unlock()
	if ok && wasEmpty {
		r.cfg.OnWake()
	}
}

// Start queues this side's HELLO.
func (r *Relay) Start() {
	r.push(wire.Frame{Type: wire.TypeHello, Payload: wire.Hello{Version: wire.Version}.Payload()}, false)
}

// Next returns up to max bytes to write to BLE NET rx, or nil when nothing is queued.
func (r *Relay) Next(max int) []byte {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.q.next(max)
}

// Receive consumes bytes from BLE NET tx notifications.
func (r *Relay) Receive(p []byte) error {
	r.recvMu.Lock()
	defer r.recvMu.Unlock()
	r.mu.Lock()
	closed := r.closed
	r.mu.Unlock()
	if closed {
		return ErrClosed
	}
	err := r.dec.Write(p, r.handle)
	switch {
	case err == nil, errors.Is(err, errStop):
		return nil
	default:
		r.shutdown("protocol", true)
		return err
	}
}

func (r *Relay) handle(f wire.Frame) error {
	switch f.Type {
	case wire.TypeHello:
		h, err := wire.ParseHello(f.Payload)
		if err != nil {
			return err
		}
		if h.Version != wire.Version {
			r.shutdown("version", true)
			return errStop
		}
		r.peerHello = true
	case wire.TypeIP:
		if r.peerHello {
			r.ns.inject(f.Payload)
		}
	case wire.TypeBye:
		r.shutdown("bye", false)
		return errStop
	case wire.TypeState:
		s, err := wire.ParseState(f.Payload)
		if err != nil {
			return err
		}
		r.cfg.OnState(s)
	}
	return nil // unknown types: skipped
}

// Stop queues BYE as the last frame, ends every flow and the netstack.
func (r *Relay) Stop() { r.shutdown("stopped", true) }

func (r *Relay) shutdown(reason string, bye bool) {
	r.closeOnce.Do(func() {
		r.mu.Lock()
		r.closed = true
		r.mu.Unlock()
		if bye {
			r.push(wire.Frame{Type: wire.TypeBye}, true)
		}
		r.ns.close()
		r.cfg.OnClosed(reason)
	})
}

// SetPolicy replaces the reach policy for new flows.
func (r *Relay) SetPolicy(p policy.Policy) { r.ns.policy.Store(&p) }

// DialPebble opens a TCP connection to the pebble's port over BLE NET.
func (r *Relay) DialPebble(ctx context.Context, port uint16) (net.Conn, error) {
	return r.ns.dialPebble(ctx, port)
}

// ServeProxy pipes every connection accepted on ln to the pebble's port, until ln closes.
func (r *Relay) ServeProxy(ln net.Listener, port uint16) error { return r.ns.serveProxy(ln, port) }
