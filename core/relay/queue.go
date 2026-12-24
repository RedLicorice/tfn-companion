package relay

import "github.com/RedLicorice/thinG-companion/core/wire"

// queue is the outbound byte stream to the pebble, kept as whole encoded frames so that a full
// queue drops IP packets whole (TCP recovers) and never cuts a frame. Not safe for concurrent use.
type queue struct {
	cap    int
	frames [][]byte
	off    int // bytes of frames[0] already handed out
	bytes  int // queued bytes not handed out yet
}

// push queues f. IP frames are refused when they would exceed cap; control frames never are.
func (q *queue) push(f wire.Frame) bool {
	enc := wire.Append(nil, f)
	if f.Type == wire.TypeIP && q.bytes+len(enc) > q.cap {
		return false
	}
	q.frames = append(q.frames, enc)
	q.bytes += len(enc)
	return true
}

func (q *queue) empty() bool { return q.bytes == 0 }

// next returns up to max bytes of the stream, possibly spanning frames, or nil when empty.
func (q *queue) next(max int) []byte {
	if q.empty() || max <= 0 {
		return nil
	}
	out := make([]byte, 0, min(max, q.bytes))
	for len(out) < max && len(q.frames) > 0 {
		rest := q.frames[0][q.off:]
		n := min(max-len(out), len(rest))
		out = append(out, rest[:n]...)
		q.off += n
		if q.off == len(q.frames[0]) {
			q.frames[0] = nil
			q.frames = q.frames[1:]
			q.off = 0
		}
	}
	q.bytes -= len(out)
	return out
}
