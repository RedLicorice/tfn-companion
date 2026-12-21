package wire

import (
	"bytes"
	"errors"
	"reflect"
	"testing"
)

func collect(t *testing.T, d *Decoder, chunks ...[]byte) []Frame {
	t.Helper()
	var got []Frame
	for _, c := range chunks {
		if err := d.Write(c, func(f Frame) error {
			got = append(got, Frame{f.Type, append([]byte(nil), f.Payload...)})
			return nil
		}); err != nil {
			t.Fatalf("Write: %v", err)
		}
	}
	return got
}

func TestAppendLayout(t *testing.T) {
	got := Append(nil, Frame{TypeIP, []byte{1, 2, 3}})
	want := []byte{0x01, 0x03, 0x00, 1, 2, 3}
	if !bytes.Equal(got, want) {
		t.Fatalf("got % x, want % x", got, want)
	}
}

func TestDecodeSplitEveryByte(t *testing.T) {
	frames := []Frame{
		{TypeHello, Hello{Version: Version}.Payload()},
		{TypeIP, bytes.Repeat([]byte{0xab}, 600)},
		{TypeState, State{WiFiIP: true, AppID: "MINERVA"}.Payload()},
	}
	var stream []byte
	for _, f := range frames {
		stream = Append(stream, f)
	}
	var bytewise [][]byte
	for i := range stream {
		bytewise = append(bytewise, stream[i:i+1])
	}
	for name, chunks := range map[string][][]byte{"bytewise": bytewise, "whole": {stream}} {
		got := collect(t, &Decoder{}, chunks...)
		if !reflect.DeepEqual(got, frames) {
			t.Fatalf("%s: got %v frames, want %v", name, len(got), len(frames))
		}
	}
}

func TestTooLong(t *testing.T) {
	for _, f := range []Frame{{TypeIP, make([]byte, MaxIP+1)}, {TypeState, make([]byte, MaxControl+1)}} {
		var d Decoder
		err := d.Write(Append(nil, f), func(Frame) error { return nil })
		if !errors.Is(err, ErrTooLong) {
			t.Fatalf("type %d len %d: err %v, want ErrTooLong", f.Type, len(f.Payload), err)
		}
	}
}

func TestStateRoundTrip(t *testing.T) {
	for _, s := range []State{{true, "MINERVA"}, {false, ""}} {
		got, err := ParseState(s.Payload())
		if err != nil || got != s {
			t.Fatalf("got %+v %v, want %+v", got, err, s)
		}
	}
}

func TestStateInvalid(t *testing.T) {
	for _, p := range [][]byte{nil, {1, 0xff, 0xfe}} {
		if _, err := ParseState(p); err == nil {
			t.Fatalf("ParseState(% x): want error", p)
		}
	}
}

func TestHelloRoundTrip(t *testing.T) {
	h := Hello{Version: Version, Flags: 0x5}
	got, err := ParseHello(h.Payload())
	if err != nil || got != h {
		t.Fatalf("got %+v %v", got, err)
	}
	if _, err := ParseHello([]byte{1}); err == nil {
		t.Fatal("short HELLO: want error")
	}
}

func FuzzDecoder(f *testing.F) {
	f.Add(Append(Append(nil, Frame{TypeHello, []byte{1, 0}}), Frame{TypeIP, []byte{0x45, 0}}), uint8(3))
	f.Fuzz(func(t *testing.T, data []byte, step uint8) {
		n := int(step%16) + 1
		var d Decoder
		var out []byte
		for i := 0; i < len(data); i += n {
			end := min(i+n, len(data))
			if err := d.Write(data[i:end], func(fr Frame) error { out = Append(out, fr); return nil }); err != nil {
				return
			}
		}
		if !bytes.HasPrefix(data, out) {
			t.Fatalf("re-encoded frames are not a prefix of the input")
		}
	})
}
