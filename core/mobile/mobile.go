// Package tfncore is the iOS surface of the relay core, bound with gomobile (types gomobile supports only).
package tfncore

import (
	"fmt"
	"net"
	"net/netip"
	"strings"
	"sync"
	"time"

	"github.com/RedLicorice/thinG-companion/core/policy"
	"github.com/RedLicorice/thinG-companion/core/relay"
	"github.com/RedLicorice/thinG-companion/core/wire"
)

// webPort is the pebble's web server, which management reaches through ProxyPort.
const webPort = 80

// Link receives the relay's events. Calls come from Go goroutines; the platform hops to its own queue.
type Link interface {
	// Wake: bytes are waiting in Next; write them to BLE NET rx while Bluetooth can take more.
	Wake()
	// State: the pebble reported whether Wi-Fi has an IP and which app is open.
	State(wifiIP bool, appID string)
	// Closed: the relay ended ("bye", "version", "protocol", "stopped").
	Closed(reason string)
}

// Relay wraps relay.Relay for Swift.
type Relay struct {
	r *relay.Relay

	mu    sync.Mutex
	reach policy.Reach
	vpn   []netip.Prefix
	ln    net.Listener
	// served closes when the proxy on ln has ended.
	served chan struct{}
}

// NewRelay creates a relay reporting to link. Call Start once BLE NET tx is subscribed.
func NewRelay(link Link) (*Relay, error) {
	r, err := relay.New(relay.Config{
		OnWake:   link.Wake,
		OnState:  func(s wire.State) { link.State(s.WiFiIP, s.AppID) },
		OnClosed: link.Closed,
	})
	if err != nil {
		return nil, err
	}
	return &Relay{r: r, reach: policy.DefaultReach()}, nil
}

// Start queues HELLO.
func (m *Relay) Start() { m.r.Start() }

// SetActive tells the pebble whether the app is on the screen. Call it after Start.
func (m *Relay) SetActive(on bool) { m.r.SetActive(on) }

// Receive consumes the bytes of one BLE NET tx notification.
func (m *Relay) Receive(b []byte) error { return m.r.Receive(b) }

// Next returns up to max bytes for one BLE NET rx write, or nil when nothing is queued.
func (m *Relay) Next(max int) []byte { return m.r.Next(max) }

// Stop queues BYE (drain Next once more), ends every flow and closes the proxy.
func (m *Relay) Stop() {
	m.mu.Lock()
	if m.ln != nil {
		m.ln.Close()
	}
	m.mu.Unlock()
	m.r.Stop()
}

// SetReach sets which destination classes the pebble may reach.
func (m *Relay) SetReach(internet, lan, vpn bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.reach = policy.Reach{Internet: internet, LAN: lan, VPN: vpn}
	m.apply()
}

// ValidatePrefixes reports why csv is not a list of IPv4 CIDRs ("" is valid), the rule of SetVPNPrefixes.
func ValidatePrefixes(csv string) error {
	_, err := parsePrefixes(csv)
	return err
}

func parsePrefixes(csv string) ([]netip.Prefix, error) {
	var prefixes []netip.Prefix
	for _, s := range strings.Split(csv, ",") {
		if s = strings.TrimSpace(s); s == "" {
			continue
		}
		p, err := netip.ParsePrefix(s)
		if err != nil {
			return nil, err
		}
		if !p.Addr().Is4() {
			return nil, fmt.Errorf("%s is not an IPv4 prefix", s)
		}
		prefixes = append(prefixes, p.Masked())
	}
	return prefixes, nil
}

// SetVPNPrefixes sets extra VPN prefixes, comma-separated IPv4 CIDRs ("" for none). On error nothing changes.
func (m *Relay) SetVPNPrefixes(csv string) error {
	prefixes, err := parsePrefixes(csv)
	if err != nil {
		return err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	m.vpn = prefixes
	m.apply()
	return nil
}

func (m *Relay) apply() { m.r.SetPolicy(policy.Policy{Reach: m.reach, VPN: m.vpn}) }

// answers reports whether a loopback port still takes connections: iOS reclaims the listeners of a suspended app, with
// or without an error from Accept.
func answers(a net.Addr) bool {
	c, err := net.DialTimeout("tcp", a.String(), time.Second)
	if err != nil {
		return false
	}
	c.Close()
	return true
}

// ProxyPort returns a 127.0.0.1 port that reaches the pebble's web server over BLE NET.
func (m *Relay) ProxyPort() (int, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.ln != nil && !answers(m.ln.Addr()) {
		m.ln.Close()
		m.ln = nil
	}
	if m.ln == nil {
		ln, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			return 0, err
		}
		served := make(chan struct{})
		m.ln, m.served = ln, served
		go func() {
			m.r.ServeProxy(ln, webPort)
			m.mu.Lock()
			ln.Close()
			if m.ln == ln {
				m.ln = nil
			}
			m.mu.Unlock()
			close(served)
		}()
	}
	return m.ln.Addr().(*net.TCPAddr).Port, nil
}
