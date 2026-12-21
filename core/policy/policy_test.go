package policy

import (
	"net/netip"
	"testing"
)

func TestClassify(t *testing.T) {
	wg := Policy{VPN: []netip.Prefix{netip.MustParsePrefix("10.8.0.0/24")}}
	cases := []struct {
		p    Policy
		addr string
		want Class
	}{
		{Policy{}, "127.0.0.1", Blocked},
		{Policy{}, "0.0.0.0", Blocked},
		{Policy{}, "0.1.2.3", Blocked},
		{Policy{}, "240.0.0.1", Blocked},
		{Policy{}, "224.0.0.251", Blocked},
		{Policy{}, "255.255.255.255", Blocked},
		{Policy{}, "10.77.0.1", Blocked},
		{Policy{}, "10.77.0.2", Blocked},
		{Policy{}, "::1", Blocked},
		{Policy{}, "2001:db8::1", Blocked},
		{Policy{}, "100.101.102.103", VPN},
		{Policy{}, "192.168.1.10", LAN},
		{Policy{}, "172.16.5.5", LAN},
		{Policy{}, "169.254.1.1", LAN},
		{Policy{}, "10.8.0.5", LAN},
		{wg, "10.8.0.5", VPN},
		{Policy{}, "1.1.1.1", Internet},
	}
	for _, c := range cases {
		if got := c.p.Classify(netip.MustParseAddr(c.addr)); got != c.want {
			t.Errorf("%s: got %v, want %v", c.addr, got, c.want)
		}
	}
}

func TestAllowed(t *testing.T) {
	p := Policy{Reach: Reach{Internet: true}}
	for addr, want := range map[string]bool{"1.1.1.1": true, "192.168.1.10": false, "100.64.0.1": false, "127.0.0.1": false} {
		if got := p.Allowed(netip.MustParseAddr(addr)); got != want {
			t.Errorf("%s: got %v, want %v", addr, got, want)
		}
	}
	all := Policy{Reach: DefaultReach()}
	if all.Allowed(netip.MustParseAddr("127.0.0.1")) || !all.Allowed(netip.MustParseAddr("100.64.0.1")) {
		t.Error("default reach: loopback must be refused, VPN allowed")
	}
}
