// Package linkstack builds a gVisor IPv4 stack on one point-to-point link that carries raw IP packets.
// Both ends of BLE NET use it: the phone's relay and the fake pebble of the tests.
package linkstack

import (
	"fmt"
	"net/netip"

	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/icmp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
)

const (
	// NIC is the id of the only interface.
	NIC tcpip.NICID = 1
	// MTU of the link (docs/wire.md).
	MTU = 1280
)

// Link is a stack whose outgoing packets go to out and whose incoming packets come from Inject.
type Link struct {
	Stack *stack.Stack
	ep    *channel.Endpoint
	out   func(pkt []byte)
}

// Options configure New.
type Options struct {
	Addr    netip.Prefix // this end's address, e.g. 10.77.0.1/30
	Gateway netip.Addr   // default gateway; zero = the link itself (on-link)
	// Forwarding accepts packets for any destination (the relay terminates every flow).
	Forwarding bool
}

// New creates the stack. out is called for every packet the stack sends, on the sending goroutine.
func New(o Options, out func(pkt []byte)) (*Link, error) {
	s := stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol, icmp.NewProtocol4},
	})
	l := &Link{Stack: s, ep: channel.New(512, MTU, ""), out: out}
	l.ep.AddNotify(l)
	if err := s.CreateNIC(NIC, l.ep); err != nil {
		return nil, fmt.Errorf("create NIC: %v", err)
	}
	pa := tcpip.ProtocolAddress{
		Protocol:          ipv4.ProtocolNumber,
		AddressWithPrefix: o.Addr,
	}
	if err := s.AddProtocolAddress(NIC, pa, stack.AddressProperties{}); err != nil {
		return nil, fmt.Errorf("add address: %v", err)
	}
	route := tcpip.Route{Destination: header.IPv4EmptySubnet, NIC: NIC}
	if o.Gateway.IsValid() {
		route.Gateway = o.Gateway
	}
	s.SetRouteTable([]tcpip.Route{route})
	if o.Forwarding {
		if err := s.SetPromiscuousMode(NIC, true); err != nil {
			return nil, fmt.Errorf("promiscuous: %v", err)
		}
		if err := s.SetSpoofing(NIC, true); err != nil {
			return nil, fmt.Errorf("spoofing: %v", err)
		}
	}
	return l, nil
}

// WriteNotify implements channel.Notification: the stack queued packets to send.
func (l *Link) WriteNotify() {
	for {
		pkt := l.ep.Read()
		if pkt == nil {
			return
		}
		b := pkt.ToView().AsSlice()
		pkt.DecRef()
		l.out(b)
	}
}

// Inject hands one received IPv4 packet to the stack. Anything else is ignored.
func (l *Link) Inject(pkt []byte) {
	if len(pkt) < header.IPv4MinimumSize || header.IPVersion(pkt) != header.IPv4Version {
		return
	}
	pb := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(pkt)})
	l.ep.InjectInbound(ipv4.ProtocolNumber, pb)
	pb.DecRef()
}

// Close tears the stack down and waits for its goroutines.
func (l *Link) Close() {
	l.ep.Close()
	l.Stack.Close()
	l.Stack.Wait()
}

// FullAddr builds a gVisor endpoint address on the NIC.
func FullAddr(ap netip.AddrPort) tcpip.FullAddress {
	return tcpip.FullAddress{NIC: NIC, Addr: ap.Addr().Unmap(), Port: ap.Port()}
}
