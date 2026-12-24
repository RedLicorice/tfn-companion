package tfncore

import (
	"errors"
	"os"

	"github.com/braheezy/shine-mp3/pkg/mp3"
	"github.com/go-audio/wav"
)

// mp3Pass is the samples of one MP3 frame; the encoder takes whole frames only.
const mp3Pass = 1152

// WavToMp3 encodes the 16-bit mono WAV file wavPath (what the pebble records) as the MP3 file mp3Path.
func WavToMp3(wavPath, mp3Path string) error {
	in, err := os.Open(wavPath)
	if err != nil {
		return err
	}
	defer in.Close()
	d := wav.NewDecoder(in)
	if !d.IsValidFile() || d.BitDepth != 16 || d.NumChans != 1 {
		return errors.New("not a 16-bit mono WAV file")
	}
	// AUDIO_SAMPLE_RATE of the firmware. The encoder writes broken files at some other rates (16 and 44.1 kHz).
	if d.SampleRate != 24000 {
		return errors.New("not the pebble's sample rate")
	}
	pcm, err := d.FullPCMBuffer()
	if err != nil {
		return err
	}
	// Whole frames, and one of silence that pushes the last samples out of the encoder.
	samples := make([]int16, (len(pcm.Data)+mp3Pass-1)/mp3Pass*mp3Pass+mp3Pass)
	for i, s := range pcm.Data {
		samples[i] = int16(s)
	}
	// The name appears with the whole file only.
	part := mp3Path + ".part"
	out, err := os.Create(part)
	if err != nil {
		return err
	}
	defer os.Remove(part) // no longer there after the rename
	err = mp3.NewEncoder(int(d.SampleRate), 1).Write(out, samples)
	if err = errors.Join(err, out.Close()); err != nil {
		return err
	}
	return os.Rename(part, mp3Path)
}
