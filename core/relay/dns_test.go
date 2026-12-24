package relay

import (
	"context"
	"net/netip"
	"testing"
	"time"

	"github.com/RedLicorice/thinG-companion/core/relay/pebbletest"
	"golang.org/x/net/dns/dnsmessage"
)

func dnsPair(t *testing.T) *pebbletest.Pebble {
	t.Helper()
	_, p := newPair(t, Config{Resolve: func(_ context.Context, host string) ([]netip.Addr, error) {
		if host == "pebble.example." || host == "pebble.example" {
			return []netip.Addr{netip.MustParseAddr("192.0.2.7")}, nil
		}
		return nil, nil
	}})
	return p
}

func query(t *testing.T, p *pebbletest.Pebble, junk []byte, name string, typ dnsmessage.Type) dnsmessage.Message {
	t.Helper()
	c, err := p.DialUDP("10.77.0.1:53")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if junk != nil {
		c.Write(junk)
	}
	q := dnsmessage.Message{
		Header:    dnsmessage.Header{ID: 0x1234, RecursionDesired: true},
		Questions: []dnsmessage.Question{{Name: dnsmessage.MustNewName(name), Type: typ, Class: dnsmessage.ClassINET}},
	}
	b, err := q.Pack()
	if err != nil {
		t.Fatal(err)
	}
	c.Write(b)
	c.SetReadDeadline(time.Now().Add(5 * time.Second))
	buf := make([]byte, 1500)
	n, err := c.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	var m dnsmessage.Message
	if err := m.Unpack(buf[:n]); err != nil {
		t.Fatal(err)
	}
	if m.ID != 0x1234 || !m.Response {
		t.Fatalf("bad header %+v", m.Header)
	}
	return m
}

func TestDNSA(t *testing.T) {
	m := query(t, dnsPair(t), nil, "pebble.example.", dnsmessage.TypeA)
	if m.RCode != dnsmessage.RCodeSuccess || len(m.Answers) != 1 {
		t.Fatalf("rcode %v answers %d", m.RCode, len(m.Answers))
	}
	if a := m.Answers[0].Body.(*dnsmessage.AResource).A; a != [4]byte{192, 0, 2, 7} {
		t.Fatalf("got %v", a)
	}
}

func TestDNSNXDomain(t *testing.T) {
	if m := query(t, dnsPair(t), nil, "nowhere.example.", dnsmessage.TypeA); m.RCode != dnsmessage.RCodeNameError {
		t.Fatalf("rcode %v, want NXDOMAIN", m.RCode)
	}
}

func TestDNSAAAAEmpty(t *testing.T) {
	m := query(t, dnsPair(t), nil, "pebble.example.", dnsmessage.TypeAAAA)
	if m.RCode != dnsmessage.RCodeSuccess || len(m.Answers) != 0 {
		t.Fatalf("rcode %v answers %d, want empty NOERROR", m.RCode, len(m.Answers))
	}
}

func TestDNSOtherNotImp(t *testing.T) {
	if m := query(t, dnsPair(t), nil, "pebble.example.", dnsmessage.TypeTXT); m.RCode != dnsmessage.RCodeNotImplemented {
		t.Fatalf("rcode %v, want NOTIMP", m.RCode)
	}
}

func TestDNSMalformedIgnored(t *testing.T) {
	m := query(t, dnsPair(t), []byte{0xde, 0xad}, "pebble.example.", dnsmessage.TypeA)
	if len(m.Answers) != 1 {
		t.Fatalf("answers %d after junk", len(m.Answers))
	}
}
