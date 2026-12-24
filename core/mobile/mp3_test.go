package tfncore

import (
	"encoding/binary"
	"math"
	"os"
	"path/filepath"
	"testing"
)

// wavFile writes a sine as the pebble's export_wav does.
func wavFile(t *testing.T, rate, samples, chans int) string {
	t.Helper()
	b := []byte("RIFF")
	le := binary.LittleEndian
	b = le.AppendUint32(b, uint32(36+samples*2))
	b = append(b, "WAVEfmt "...)
	b = le.AppendUint32(b, 16)
	b = le.AppendUint16(b, 1)
	b = le.AppendUint16(b, uint16(chans))
	b = le.AppendUint32(b, uint32(rate))
	b = le.AppendUint32(b, uint32(rate*2*chans))
	b = le.AppendUint16(b, uint16(2*chans))
	b = le.AppendUint16(b, 16)
	b = append(b, "data"...)
	b = le.AppendUint32(b, uint32(samples*2))
	for i := range samples {
		b = le.AppendUint16(b, uint16(int16(12000*math.Sin(2*math.Pi*440*float64(i)/float64(rate)))))
	}
	p := filepath.Join(t.TempDir(), "in.wav")
	if err := os.WriteFile(p, b, 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestWavToMp3(t *testing.T) {
	in := wavFile(t, 24000, 2*24000+17, 1) // not a whole number of frames
	out := filepath.Join(t.TempDir(), "out.mp3")
	if err := WavToMp3(in, out); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	const frame, samples = 72 * 128000 / 24000, 576 // MPEG-2 layer III, 128 kbit/s
	if n := len(b) / frame; len(b)%frame != 0 || n*samples < 2*24000+17 || n*samples > 2*24000+17+3*mp3Pass {
		t.Fatalf("%d bytes: not two seconds of whole frames", len(b))
	}
	for i := 0; i < len(b); i += frame {
		if b[i] != 0xff || b[i+1] != 0xf3 {
			t.Fatalf("no frame header at %d: % x", i, b[i:i+4])
		}
	}
}

func TestWavToMp3Refuses(t *testing.T) {
	text := filepath.Join(t.TempDir(), "text.wav")
	os.WriteFile(text, []byte("hello"), 0o600)
	for name, in := range map[string]string{"text": text, "stereo": wavFile(t, 24000, 4000, 2), "rate": wavFile(t, 44100, 4000, 1)} {
		out := filepath.Join(t.TempDir(), "out.mp3")
		if err := WavToMp3(in, out); err == nil {
			t.Errorf("%s: no error", name)
		}
		if _, err := os.Stat(out); err == nil {
			t.Errorf("%s: left a file", name)
		}
	}
}
