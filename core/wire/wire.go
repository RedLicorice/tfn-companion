// Package wire is the BLE NET frame codec shared by the pebble and the phone (docs/wire.md).
//
// Each direction is a byte stream of frames [type u8][len u16 LE][payload]; Bluetooth writes and
// notifications may cut it anywhere.
package wire

import (
	"encoding/binary"
	"errors"
	"unicode/utf8"
)

// Frame types.
const (
	TypeHello uint8 = 0x00
	TypeIP    uint8 = 0x01
	TypeBye   uint8 = 0x02
	TypeState uint8 = 0x03
	// TypeActive: phone to pebble, one byte: 1 while the app is on the phone's screen.
	TypeActive uint8 = 0x04
)

const (
	// Version is the protocol version carried in HELLO.
	Version uint8 = 1
	// MaxIP is the largest IP frame payload (the interface MTU).
	MaxIP = 1280
	// MaxControl is the largest payload of any other frame type.
	MaxControl = 255

	headerLen = 3
)

var (
	// ErrTooLong reports a frame longer than its type allows; the stream cannot be trusted after it.
	ErrTooLong = errors.New("wire: frame too long")
	// ErrBadPayload reports a HELLO or STATE payload that does not parse.
	ErrBadPayload = errors.New("wire: bad payload")
)

// Frame is one decoded frame. Payload is only valid during the emit callback.
type Frame struct {
	Type    uint8
	Payload []byte
}

// Append encodes f at the end of dst.
func Append(dst []byte, f Frame) []byte {
	dst = append(dst, f.Type)
	dst = binary.LittleEndian.AppendUint16(dst, uint16(len(f.Payload)))
	return append(dst, f.Payload...)
}

func maxLen(t uint8) int {
	if t == TypeIP {
		return MaxIP
	}
	return MaxControl
}

// Decoder turns a byte stream cut at arbitrary points back into frames.
type Decoder struct {
	buf []byte // the incomplete frame carried between calls
}

// Write consumes p and calls emit for every complete frame, in order. Unknown types are emitted too.
func (d *Decoder) Write(p []byte, emit func(Frame) error) error {
	for len(p) > 0 {
		if len(d.buf) < headerLen {
			n := min(headerLen-len(d.buf), len(p))
			d.buf, p = append(d.buf, p[:n]...), p[n:]
			if len(d.buf) < headerLen {
				return nil
			}
		}
		size := int(binary.LittleEndian.Uint16(d.buf[1:headerLen]))
		if size > maxLen(d.buf[0]) {
			return ErrTooLong
		}
		n := min(headerLen+size-len(d.buf), len(p))
		d.buf, p = append(d.buf, p[:n]...), p[n:]
		if len(d.buf) < headerLen+size {
			return nil
		}
		f := Frame{Type: d.buf[0], Payload: d.buf[headerLen:]}
		d.buf = d.buf[:0]
		if err := emit(f); err != nil {
			return err
		}
	}
	return nil
}

// Hello is the first frame each way after subscribing.
type Hello struct {
	Version, Flags uint8
}

// ParseHello parses a HELLO payload.
func ParseHello(p []byte) (Hello, error) {
	if len(p) < 2 {
		return Hello{}, ErrBadPayload
	}
	return Hello{Version: p[0], Flags: p[1]}, nil
}

// Payload encodes h.
func (h Hello) Payload() []byte { return []byte{h.Version, h.Flags} }

// State is what the pebble reports at subscribe and on each change.
type State struct {
	WiFiIP bool   // Wi-Fi STA has an IP
	AppID  string // the open app's id, may be empty
}

// ParseState parses a STATE payload.
func ParseState(p []byte) (State, error) {
	if len(p) < 1 || !utf8.Valid(p[1:]) {
		return State{}, ErrBadPayload
	}
	return State{WiFiIP: p[0] != 0, AppID: string(p[1:])}, nil
}

// Payload encodes s.
func (s State) Payload() []byte {
	b := []byte{0}
	if s.WiFiIP {
		b[0] = 1
	}
	return append(b, s.AppID...)
}
