#ifndef CAUDIO_H
#define CAUDIO_H
#include <stdbool.h>
#include <stdint.h>

// MARK: Decoder (FFmpeg): any audio format in, 32-bit float stereo at a fixed rate out.

typedef struct VODecoder VODecoder;

typedef struct {
    void *context;
    /// Returns the bytes read, 0 at the end of the file, or -1 when the source failed.
    int (*read)(void *context, uint8_t *buffer, int size);
    /// Moves the read position. Returns -1 if that isn't possible.
    int64_t (*seek)(void *context, int64_t offset);
    /// Total bytes, or -1 if unknown.
    int64_t (*size)(void *context);
} VOSource;

enum {
    VO_EOF = 0,
    VO_ERROR_SOURCE = -1,   // reading failed (network): worth retrying
    VO_ERROR_FORMAT = -2,   // not an audio file we can decode
};

/// `hint` is a file name such as "track.flac"; it only helps format detection.
VODecoder *vo_open(VOSource source, const char *hint, int outputRate, int *error);
/// Fills up to `frames` frames per channel. Returns frames written, VO_EOF or an error.
/// Damaged parts of a file are skipped, they never end playback.
int vo_decode(VODecoder *decoder, float *left, float *right, int frames);
/// Sample-accurate seek. Returns false if the file can't seek.
bool vo_seek(VODecoder *decoder, double seconds);
double vo_duration(const VODecoder *decoder);
const char *vo_codec(const VODecoder *decoder);
const char *vo_container(const VODecoder *decoder);
int vo_source_rate(const VODecoder *decoder);
int vo_source_bits(const VODecoder *decoder);
int vo_source_channels(const VODecoder *decoder);
/// Damaged packets skipped so far.
int vo_damaged(const VODecoder *decoder);
void vo_close(VODecoder *decoder);

// MARK: Ring buffer between the decoder thread and the realtime audio thread. Lock-free, one reader, one writer.

typedef struct VORing VORing;

VORing *vo_ring_create(int capacityFrames, int sampleRate);
void vo_ring_free(VORing *ring);
/// Frames the writer can add right now.
int vo_ring_space(const VORing *ring);
/// `voiceLeft` and `voiceRight` are the singing contained in `left` and `right`, or NULL if unknown.
void vo_ring_write(VORing *ring, const float *left, const float *right, const float *voiceLeft, const float *voiceRight, int frames);
/// Puts other audio in place of what's waiting from `frame` on, blending over in the first `blend` frames. What comes after it is dropped.
/// `frame` has to be well ahead of the reader and not behind the end of what's written.
void vo_ring_replace(VORing *ring, int64_t frame, const float *left, const float *right, const float *voiceLeft, const float *voiceRight, int frames, int blend);
/// How much of the singing is heard, 0...1. Takes effect at once.
void vo_ring_set_voice(VORing *ring, float share);
/// Absolute frame counters since creation.
int64_t vo_ring_written(const VORing *ring);
int64_t vo_ring_played(const VORing *ring);
/// Drops everything written so far. Takes effect on the next render.
void vo_ring_flush(VORing *ring);
void vo_ring_set_playing(VORing *ring, bool playing);
/// Realtime thread: always fills `frames` (silence when paused or empty), with short fades so nothing clicks.
void vo_ring_render(VORing *ring, float *left, float *right, int frames);
/// Loudness of six bands of what's being heard, bass first, 0...1.
void vo_ring_levels(const VORing *ring, float *out);
/// How many frames have to be there before anything is heard, after a flush and after running dry. 0: whatever is there plays.
/// Lowering it lets go of what's held back already.
void vo_ring_set_patience(VORing *ring, int frames);
/// Holding back what's there until there's enough of it.
bool vo_ring_holding(const VORing *ring);
/// Applies a pending flush while the audio engine isn't running.
void vo_ring_settle(VORing *ring);

#endif
