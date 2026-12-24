package relay

import (
	"bytes"
	"testing"

	"github.com/RedLicorice/thinG-companion/core/wire"
)

func TestQueueDropsWholeIPFrames(t *testing.T) {
	q := queue{cap: 4096}
	accepted := 0
	for range 10 {
		if q.push(wire.Frame{Type: wire.TypeIP, Payload: bytes.Repeat([]byte{7}, 1000)}) {
			accepted++
		}
	}
	if accepted != 4 {
		t.Fatalf("accepted %d IP frames, want 4", accepted)
	}
	if !q.push(wire.Frame{Type: wire.TypeBye}) {
		t.Fatal("BYE refused on a full queue")
	}
	var d wire.Decoder
	var types []uint8
	for {
		b := q.next(244)
		if b == nil {
			break
		}
		if len(b) > 244 {
			t.Fatalf("chunk of %d bytes", len(b))
		}
		if err := d.Write(b, func(f wire.Frame) error { types = append(types, f.Type); return nil }); err != nil {
			t.Fatal(err)
		}
	}
	want := []uint8{wire.TypeIP, wire.TypeIP, wire.TypeIP, wire.TypeIP, wire.TypeBye}
	if !bytes.Equal(types, want) {
		t.Fatalf("got %v, want %v", types, want)
	}
	if !q.push(wire.Frame{Type: wire.TypeIP, Payload: make([]byte, 1000)}) {
		t.Fatal("drained queue refused an IP frame")
	}
}
