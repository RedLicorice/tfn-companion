package relay

import (
	"context"
	"errors"
	"net"
	"sync"

	"github.com/RedLicorice/thinG-companion/core/policy"
	"github.com/RedLicorice/thinG-companion/core/wire"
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

	mu     sync.Mutex // guards q and closed; never held while calling back
	q      queue
	closed bool

	recvMu    sync.Mutex // serializes Receive: one decoder, one stream
	dec       wire.Decoder
	peerHello bool
}

// New creates a stopped relay; call Start to send HELLO.
func New(cfg Config) (*Relay, error) {
	cfg = cfg.withDefaults()
	r := &Relay{cfg: cfg, q: queue{cap: cfg.QueueBytes}}
	ns, err := newNetStack(cfg, func(pkt []byte) { r.push(wire.Frame{Type: wire.TypeIP, Payload: pkt}) })
	if err != nil {
		return nil, err
	}
	r.ns = ns
	return r, nil
}

// push queues f and fires OnWake when the queue was empty. Nothing passes after close.
func (r *Relay) push(f wire.Frame) {
	r.mu.Lock()
	if r.closed {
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
	r.push(wire.Frame{Type: wire.TypeHello, Payload: wire.Hello{Version: wire.Version}.Payload()})
}

// SetActive tells the pebble whether the app is on the phone's screen: it keeps the link fast then.
func (r *Relay) SetActive(on bool) {
	b := byte(0)
	if on {
		b = 1
	}
	r.push(wire.Frame{Type: wire.TypeActive, Payload: []byte{b}})
}

// Next returns up to max bytes to write to BLE NET rx, or nil when nothing is queued.
func (r *Relay) Next(max int) []byte {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.q.next(max)
}

// Receive consumes bytes from BLE NET tx notifications.
func (r *Relay) Receive(p []byte) error {
	reason, err := r.decode(p)
	if reason != "" {
		r.shutdown(reason, reason != "bye") // outside recvMu: callbacks may re-enter
	}
	return err
}

// decode runs the frames of p and returns the reason to close, if any.
func (r *Relay) decode(p []byte) (closeReason string, err error) {
	r.recvMu.Lock()
	defer r.recvMu.Unlock()
	if r.isClosed() {
		return "", ErrClosed
	}
	err = r.dec.Write(p, func(f wire.Frame) error { return r.handle(f, &closeReason) })
	switch {
	case closeReason != "":
		return closeReason, nil
	case err != nil && !errors.Is(err, errStop):
		return "protocol", err
	}
	return "", nil
}

func (r *Relay) handle(f wire.Frame, closeReason *string) error {
	if r.isClosed() { // Stop ran meanwhile: nothing more reaches the stack or the platform
		return errStop
	}
	switch f.Type {
	case wire.TypeHello:
		h, err := wire.ParseHello(f.Payload)
		if err != nil {
			return err
		}
		if h.Version != wire.Version {
			*closeReason = "version"
			return errStop
		}
		r.peerHello = true
	case wire.TypeIP:
		if r.peerHello {
			r.ns.inject(f.Payload)
		}
	case wire.TypeBye:
		*closeReason = "bye"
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

func (r *Relay) isClosed() bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.closed
}

// Stop queues BYE as the last frame, ends every flow and the netstack.
func (r *Relay) Stop() { r.shutdown("stopped", true) }

// shutdown closes once. No lock is held while it calls back (OnWake, OnClosed), so callbacks may
// call Stop, Next or Receive.
func (r *Relay) shutdown(reason string, bye bool) {
	r.mu.Lock()
	if r.closed {
		r.mu.Unlock()
		return
	}
	r.closed = true
	wasEmpty := r.q.empty()
	if bye {
		r.q.push(wire.Frame{Type: wire.TypeBye})
	}
	r.mu.Unlock()
	if bye && wasEmpty {
		r.cfg.OnWake()
	}
	r.ns.close()
	r.cfg.OnClosed(reason)
}

// SetPolicy replaces the reach policy for new flows.
func (r *Relay) SetPolicy(p policy.Policy) { r.ns.policy.Store(&p) }

// DialPebble opens a TCP connection to the pebble's port over BLE NET.
func (r *Relay) DialPebble(ctx context.Context, port uint16) (net.Conn, error) {
	return r.ns.dialPebble(ctx, port)
}

// ServeProxy pipes every connection accepted on ln to the pebble's port, until ln closes.
func (r *Relay) ServeProxy(ln net.Listener, port uint16) error { return r.ns.serveProxy(ln, port) }
