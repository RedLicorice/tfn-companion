package tfncore

import (
	"net"
	"strconv"
	"testing"
)

type nopLink struct{}

func (nopLink) Wake()                {}
func (nopLink) State(bool, string)   {}
func (nopLink) Closed(reason string) {}

func newTestRelay(t *testing.T) *Relay {
	t.Helper()
	r, err := NewRelay(nopLink{})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(r.Stop)
	return r
}

func TestSetVPNPrefixesRejectsGarbage(t *testing.T) {
	r := newTestRelay(t)
	if err := r.SetVPNPrefixes("10.8.0.0/24, 10.9.0.0/16"); err != nil {
		t.Fatal(err)
	}
	if err := r.SetVPNPrefixes("10.8.0.0/24,x"); err == nil {
		t.Fatal("garbage accepted")
	}
	if got := len(r.vpn); got != 2 {
		t.Fatalf("previous prefixes not kept: %d", got)
	}
	if err := r.SetVPNPrefixes(""); err != nil || len(r.vpn) != 0 {
		t.Fatalf("empty list: %v, %d prefixes", err, len(r.vpn))
	}
}

func TestProxyPortStable(t *testing.T) {
	r := newTestRelay(t)
	a, err := r.ProxyPort()
	if err != nil {
		t.Fatal(err)
	}
	b, _ := r.ProxyPort()
	if a != b || a == 0 {
		t.Fatalf("ports %d, %d", a, b)
	}
	c, err := net.Dial("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(a)))
	if err != nil {
		t.Fatalf("proxy not listening on loopback: %v", err)
	}
	c.Close()
}
