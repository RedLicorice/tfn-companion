// Package policy decides which destinations the pebble may reach through the phone.
package policy

import "net/netip"

// Class is the kind of a destination address.
type Class int

const (
	Blocked Class = iota // never reachable: the phone itself, multicast, reserved, the link subnet, non-IPv4
	Internet
	LAN
	VPN
)

func (c Class) String() string {
	return [...]string{"blocked", "internet", "lan", "vpn"}[c]
}

// Reach holds the user's toggles.
type Reach struct {
	Internet, LAN, VPN bool
}

// DefaultReach allows everything that is not Blocked.
func DefaultReach() Reach { return Reach{Internet: true, LAN: true, VPN: true} }

// Policy classifies and filters destinations.
type Policy struct {
	Reach Reach
	VPN   []netip.Prefix // extra VPN prefixes (e.g. WireGuard), checked before the LAN ranges
}

var (
	linkNet  = netip.MustParsePrefix("10.77.0.0/30")
	thisNet  = netip.MustParsePrefix("0.0.0.0/8")   // "this network": some stacks route it to the host itself
	reserved = netip.MustParsePrefix("240.0.0.0/4") // reserved and the limited broadcast
	tailnet  = netip.MustParsePrefix("100.64.0.0/10")
	lanNets  = []netip.Prefix{
		netip.MustParsePrefix("10.0.0.0/8"),
		netip.MustParsePrefix("172.16.0.0/12"),
		netip.MustParsePrefix("192.168.0.0/16"),
		netip.MustParsePrefix("169.254.0.0/16"),
	}
)

// Classify returns the class of a.
func (p Policy) Classify(a netip.Addr) Class {
	a = a.Unmap()
	if !a.Is4() || a.IsLoopback() || a.IsMulticast() || thisNet.Contains(a) || reserved.Contains(a) || linkNet.Contains(a) {
		return Blocked
	}
	if tailnet.Contains(a) {
		return VPN
	}
	for _, n := range p.VPN {
		if n.Contains(a) {
			return VPN
		}
	}
	for _, n := range lanNets {
		if n.Contains(a) {
			return LAN
		}
	}
	return Internet
}

// Allowed reports whether the pebble may reach a.
func (p Policy) Allowed(a netip.Addr) bool {
	switch p.Classify(a) {
	case Internet:
		return p.Reach.Internet
	case LAN:
		return p.Reach.LAN
	case VPN:
		return p.Reach.VPN
	}
	return false
}
