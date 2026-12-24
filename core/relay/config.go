// Package relay is the phone end of BLE NET: it terminates the pebble's IP traffic in a userspace
// netstack and opens the matching real sockets on the phone (the tun2socks "direct" pattern).
package relay

import (
	"context"
	"net"
	"net/netip"
	"time"

	"github.com/RedLicorice/thinG-companion/core/policy"
	"github.com/RedLicorice/thinG-companion/core/wire"
)

// Config configures a Relay. Zero fields take the defaults of withDefaults.
type Config struct {
	// Dial opens the real socket for a pebble flow ("tcp" or "udp", "ip:port").
	Dial func(ctx context.Context, network, addr string) (net.Conn, error)
	// Resolve answers the pebble's DNS A queries.
	Resolve func(ctx context.Context, host string) ([]netip.Addr, error)
	// Policy is the initial reach policy; nil = everything but Blocked.
	Policy      *policy.Policy
	DialTimeout time.Duration // per real dial
	UDPIdle     time.Duration // a UDP flow ends after this long without a packet

	OnWake   func()           // the outbound queue went from empty to non-empty
	OnState  func(wire.State) // the pebble sent STATE
	OnClosed func(reason string)

	QueueBytes int // outbound queue cap
}

func (c Config) withDefaults() Config {
	if c.Dial == nil {
		var d net.Dialer
		c.Dial = d.DialContext
	}
	if c.Resolve == nil {
		c.Resolve = func(ctx context.Context, host string) ([]netip.Addr, error) {
			return net.DefaultResolver.LookupNetIP(ctx, "ip4", host)
		}
	}
	if c.Policy == nil {
		c.Policy = &policy.Policy{Reach: policy.DefaultReach()}
	}
	if c.DialTimeout == 0 {
		c.DialTimeout = 10 * time.Second
	}
	if c.UDPIdle == 0 {
		c.UDPIdle = 60 * time.Second
	}
	if c.OnWake == nil {
		c.OnWake = func() {}
	}
	if c.OnState == nil {
		c.OnState = func(wire.State) {}
	}
	if c.OnClosed == nil {
		c.OnClosed = func(string) {}
	}
	if c.QueueBytes == 0 {
		c.QueueBytes = 64 << 10
	}
	return c
}
