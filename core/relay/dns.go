package relay

import (
	"context"
	"net"
	"strings"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

const (
	dnsIdle = 10 * time.Second // a DNS flow (one pebble source port) ends after this long without a query
	dnsTTL  = 60
)

// serveDNS answers the pebble's queries to 10.77.0.1:53 with the phone's resolver, so names only the
// phone can resolve (e.g. Tailscale MagicDNS) work on the pebble.
func (n *netStack) serveDNS(c net.Conn) {
	stop := context.AfterFunc(n.ctx, func() { c.Close() })
	defer stop()
	defer c.Close()
	buf := make([]byte, 1500)
	for {
		c.SetReadDeadline(time.Now().Add(dnsIdle))
		k, err := c.Read(buf)
		if err != nil {
			return
		}
		if resp := n.answer(buf[:k]); resp != nil {
			c.Write(resp)
		}
	}
}

// answer builds the response to one query, or nil to drop a malformed one.
func (n *netStack) answer(q []byte) []byte {
	var p dnsmessage.Parser
	h, err := p.Start(q)
	if err != nil || h.Response {
		return nil
	}
	question, err := p.Question()
	if err != nil {
		return nil
	}
	rh := dnsmessage.Header{ID: h.ID, Response: true, RecursionDesired: h.RecursionDesired, RecursionAvailable: true}
	var addrs [][4]byte
	switch question.Type {
	case dnsmessage.TypeA:
		ctx, cancel := context.WithTimeout(n.ctx, n.cfg.DialTimeout)
		found, err := n.cfg.Resolve(ctx, strings.TrimSuffix(question.Name.String(), "."))
		cancel()
		for _, a := range found {
			if a = a.Unmap(); a.Is4() {
				addrs = append(addrs, a.As4())
			}
		}
		if err != nil || len(addrs) == 0 {
			rh.RCode = dnsmessage.RCodeNameError
		}
	case dnsmessage.TypeAAAA:
		// IPv4-only link: an empty answer tells the pebble to use A.
	default:
		rh.RCode = dnsmessage.RCodeNotImplemented
	}
	b := dnsmessage.NewBuilder(nil, rh)
	b.EnableCompression()
	if b.StartQuestions() != nil || b.Question(question) != nil || b.StartAnswers() != nil {
		return nil
	}
	for _, a := range addrs {
		rr := dnsmessage.ResourceHeader{Name: question.Name, Class: dnsmessage.ClassINET, TTL: dnsTTL}
		if b.AResource(rr, dnsmessage.AResource{A: a}) != nil {
			return nil
		}
	}
	resp, err := b.Finish()
	if err != nil {
		return nil
	}
	return resp
}
