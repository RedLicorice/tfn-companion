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

func TestProxyPortComesBack(t *testing.T) {
	r := newTestRelay(t)
	if _, err := r.ProxyPort(); err != nil {
		t.Fatal(err)
	}
	r.mu.Lock()
	r.ln.Close() // iOS reclaims the listening sockets of a suspended app
	ended := r.served
	r.mu.Unlock()
	<-ended
	p, err := r.ProxyPort()
	if err != nil {
		t.Fatal(err)
	}
	c, err := net.Dial("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(p)))
	if err != nil {
		t.Fatalf("no proxy after its listener died: %v", err)
	}
	c.Close()
}

// deadListener is a listener that iOS reclaimed: its port refuses connections and Accept never returns.
type deadListener struct {
	addr   net.Addr
	closed chan struct{}
}

func (d deadListener) Accept() (net.Conn, error) { <-d.closed; return nil, net.ErrClosed }
func (d deadListener) Close() error              { close(d.closed); return nil }
func (d deadListener) Addr() net.Addr            { return d.addr }

func TestProxyPortReplacesASilentlyDeadListener(t *testing.T) {
	r := newTestRelay(t)
	gone, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	gone.Close()
	r.mu.Lock()
	r.ln = deadListener{gone.Addr(), make(chan struct{})}
	r.mu.Unlock()
	p, err := r.ProxyPort()
	if err != nil {
		t.Fatal(err)
	}
	c, err := net.Dial("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(p)))
	if err != nil {
		t.Fatalf("the port of a dead listener was given out: %v", err)
	}
	c.Close()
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

func TestValidatePrefixes(t *testing.T) {
	for _, ok := range []string{"", " 10.8.0.0/24 , 100.64.0.0/10", "10.8.0.0/24,"} {
		if err := ValidatePrefixes(ok); err != nil {
			t.Errorf("%q refused: %v", ok, err)
		}
	}
	for _, bad := range []string{"10.8.0.0", "10.8.0.0/33", "10.8.0.256/24", "010.0.0.0/8", "10.0.0.0/08", "+10.0.0.0/8", "fd00::/8", "x"} {
		if err := ValidatePrefixes(bad); err == nil {
			t.Errorf("%q accepted", bad)
		}
	}
}

func TestSetVPNPrefixesRejectsIPv6(t *testing.T) {
	r := newTestRelay(t)
	if err := r.SetVPNPrefixes("fd00::/8"); err == nil {
		t.Fatal("IPv6 prefix accepted: the relay is IPv4 only")
	}
}
