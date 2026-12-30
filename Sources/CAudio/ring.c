#include "CAudio.h"
#include <stdatomic.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

struct VORing {
    float *left, *right;
    float *voiceLeft, *voiceRight; // the part of left and right that is singing, if known
    int64_t capacity;
    _Atomic int64_t written, played, flushTo;
    atomic_bool playing;
    _Atomic float voice; // how much of the singing stays
    _Atomic int patience, hold; // frames that have to be there after running dry, and the ones it waits for right now
    // Audio thread only.
    float gain, step, fast, slow, voiceNow;
    float *tailLeft, *tailRight; // what was playing when the buffer was flushed, fading out under the new audio
    int tailAt, tailEnd, tailSize;
    float low[5], peak[6], follow[5], decay;
    _Atomic float level[6];
};

VORing *vo_ring_create(int capacity, int rate) {
    VORing *r = calloc(1, sizeof(VORing));
    r->left = calloc(capacity, sizeof(float));
    r->right = calloc(capacity, sizeof(float));
    r->voiceLeft = calloc(capacity, sizeof(float));
    r->voiceRight = calloc(capacity, sizeof(float));
    r->capacity = capacity;
    r->voice = r->voiceNow = 1;
    r->tailSize = rate * 15 / 100;
    r->tailLeft = calloc(r->tailSize, sizeof(float));
    r->tailRight = calloc(r->tailSize, sizeof(float));
    r->slow = 1.0f / (0.2f * rate);   // pausing, resuming
    r->fast = 1.0f / (0.03f * rate);  // starting a song: short, so its first beat stays crisp
    r->step = r->fast;
    const float edges[5] = {95, 220, 520, 1600, 4200};
    for (int i = 0; i < 5; i++) r->follow[i] = 1 - expf(-2 * (float)M_PI * edges[i] / rate);
    r->decay = 1.0f / (0.07f * rate);
    return r;
}

void vo_ring_free(VORing *r) {
    if (!r) return;
    free(r->left); free(r->right); free(r->voiceLeft); free(r->voiceRight); free(r->tailLeft); free(r->tailRight); free(r);
}

int64_t vo_ring_written(const VORing *r) { return atomic_load_explicit(&((VORing *)r)->written, memory_order_acquire); }

int64_t vo_ring_played(const VORing *r) {
    int64_t played = atomic_load_explicit(&((VORing *)r)->played, memory_order_acquire);
    int64_t flush = atomic_load_explicit(&((VORing *)r)->flushTo, memory_order_acquire);
    return played > flush ? played : flush;
}

// Uses the real read position, so data the audio thread may still be reading is never overwritten.
int vo_ring_space(const VORing *r) {
    int64_t played = atomic_load_explicit(&((VORing *)r)->played, memory_order_acquire);
    return (int)(r->capacity - (vo_ring_written(r) - played));
}

static void put(float *ring, int at, const float *from, int first, int frames) {
    if (!from) {
        memset(ring + at, 0, first * sizeof(float));
        memset(ring, 0, (frames - first) * sizeof(float));
        return;
    }
    memcpy(ring + at, from, first * sizeof(float));
    memcpy(ring, from + first, (frames - first) * sizeof(float));
}

void vo_ring_write(VORing *r, const float *left, const float *right, const float *voiceLeft, const float *voiceRight, int frames) {
    int64_t w = atomic_load_explicit(&r->written, memory_order_relaxed);
    int at = (int)(w % r->capacity);
    int first = frames < r->capacity - at ? frames : (int)(r->capacity - at);
    put(r->left, at, left, first, frames);
    put(r->right, at, right, first, frames);
    put(r->voiceLeft, at, voiceLeft, first, frames);
    put(r->voiceRight, at, voiceRight, first, frames);
    atomic_store_explicit(&r->written, w + frames, memory_order_release);
}

static void blend_in(float *ring, int64_t capacity, int64_t frame, const float *from, int frames, int blend, int64_t written) {
    for (int i = 0; i < frames; i++) {
        float *at = &ring[(frame + i) % capacity], new = from ? from[i] : 0;
        if (i < blend && frame + i < written) { float t = (i + 0.5f) / blend; t = t * t * (3 - 2 * t); *at += (new - *at) * t; } else *at = new;
    }
}

void vo_ring_replace(VORing *r, int64_t frame, const float *left, const float *right, const float *voiceLeft, const float *voiceRight, int frames, int blend) {
    int64_t written = atomic_load_explicit(&r->written, memory_order_relaxed);
    blend_in(r->left, r->capacity, frame, left, frames, blend, written);
    blend_in(r->right, r->capacity, frame, right, frames, blend, written);
    blend_in(r->voiceLeft, r->capacity, frame, voiceLeft, frames, blend, written);
    blend_in(r->voiceRight, r->capacity, frame, voiceRight, frames, blend, written);
    atomic_store_explicit(&r->written, frame + frames, memory_order_release);
}

void vo_ring_set_voice(VORing *r, float share) { atomic_store_explicit(&r->voice, share, memory_order_relaxed); }

void vo_ring_flush(VORing *r) { atomic_store_explicit(&r->flushTo, vo_ring_written(r), memory_order_release); }
void vo_ring_set_playing(VORing *r, bool playing) { atomic_store_explicit(&r->playing, playing, memory_order_release); }

void vo_ring_set_patience(VORing *r, int frames) { atomic_store_explicit(&r->patience, frames, memory_order_release); }
bool vo_ring_holding(const VORing *r) { return atomic_load_explicit(&((VORing *)r)->hold, memory_order_acquire) > 0; }

void vo_ring_settle(VORing *r) {
    int64_t played = atomic_load(&r->played), flush = atomic_load(&r->flushTo);
    if (flush > played) {
        atomic_store(&r->hold, atomic_load(&r->patience));
        atomic_store(&r->played, flush); r->gain = 0; r->step = r->fast; r->tailAt = r->tailEnd = 0;
    }
}

void vo_ring_levels(const VORing *r, float *out) {
    for (int i = 0; i < 6; i++) out[i] = atomic_load_explicit(&((VORing *)r)->level[i], memory_order_relaxed);
}

// Splits the sound into six bands and follows their peaks, for the little bars next to the playing song.
static void measure(VORing *r, const float *left, const float *right, int frames) {
    for (int i = 0; i < frames; i++) {
        float x = (left[i] + right[i]) * 0.5f, below = 0;
        for (int b = 0; b < 6; b++) {
            float band;
            if (b < 5) { r->low[b] += r->follow[b] * (x - r->low[b]); band = r->low[b] - below; below = r->low[b]; }
            else band = x - below;
            float size = fabsf(band);
            if (size > r->peak[b]) r->peak[b] = size; else r->peak[b] -= r->peak[b] * r->decay;
        }
    }
    // As decibels, with the treble lifted to where the bass is.
    for (int b = 0; b < 6; b++) {
        if (r->peak[b] < 1e-6f) r->peak[b] = 0;
        float level = r->peak[b] > 0 ? (20 * log10f(r->peak[b]) + 54 + b * 2.5f) / 52 : 0;
        atomic_store_explicit(&r->level[b], level < 0 ? 0 : level > 1 ? 1 : level, memory_order_relaxed);
    }
}

static inline float smooth(float x) { return x * x * (3 - 2 * x); }

// Takes the next moments of the old audio along, so a skip fades instead of cutting.
static void keep_tail(VORing *r, int64_t played, int64_t end) {
    int left = r->tailEnd - r->tailAt;
    int count = end - played < r->tailSize ? (int)(end - played) : r->tailSize;
    if (r->gain <= 0) count = 0;
    float gain = smooth(r->gain);
    for (int i = 0; i < r->tailSize; i++) {
        float l = 0, right = 0;
        if (i < left) { l = r->tailLeft[r->tailAt + i]; right = r->tailRight[r->tailAt + i]; }
        if (i < count) {
            int at = (int)((played + i) % r->capacity);
            float g = gain * smooth(1 - (float)i / count);
            float away = 1 - r->voiceNow;
            l += (r->left[at] - r->voiceLeft[at] * away) * g;
            right += (r->right[at] - r->voiceRight[at] * away) * g;
        }
        r->tailLeft[i] = l;
        r->tailRight[i] = right;
    }
    r->tailAt = 0;
    r->tailEnd = count > left ? count : left;
}

void vo_ring_render(VORing *r, float *left, float *right, int frames) {
    int64_t played = atomic_load_explicit(&r->played, memory_order_relaxed);
    int64_t flush = atomic_load_explicit(&r->flushTo, memory_order_acquire);
    if (flush > played) {
        keep_tail(r, played, flush);
        played = flush;
        r->gain = 0;
        r->step = r->fast;
        atomic_store_explicit(&r->hold, atomic_load_explicit(&r->patience, memory_order_acquire), memory_order_release);
    }
    int64_t written = atomic_load_explicit(&r->written, memory_order_acquire);
    bool playing = atomic_load_explicit(&r->playing, memory_order_acquire);
    float voice = atomic_load_explicit(&r->voice, memory_order_relaxed);
    float gain = r->gain;
    if (!playing || gain >= 1) r->step = r->slow;
    // On a slow connection, playing every little bit as it arrives would be stuttering. Better one pause, and then music again.
    int patience = atomic_load_explicit(&r->patience, memory_order_acquire), before = atomic_load_explicit(&r->hold, memory_order_relaxed), hold = before;
    if (hold > patience) hold = patience;
    if (written - played >= hold) hold = 0;
    int i = 0;
    for (; i < frames && played < written && hold == 0; i++) {
        if (playing) { if (gain < 1) { gain += r->step; if (gain > 1) gain = 1; } }
        else { gain -= r->step; if (gain <= 0) { gain = 0; break; } }
        int at = (int)(played % r->capacity);
        float g = smooth(gain);
        r->voiceNow += (voice - r->voiceNow) * 0.0008f; // about 60 ms
        float away = 1 - r->voiceNow;
        left[i] = (r->left[at] - r->voiceLeft[at] * away) * g;
        right[i] = (r->right[at] - r->voiceRight[at] * away) * g;
        played++;
    }
    if (i < frames) {
        memset(left + i, 0, (frames - i) * sizeof(float));
        memset(right + i, 0, (frames - i) * sizeof(float));
        gain = 0; // ran dry or paused: come back with a fade
        if (playing && played >= written) hold = patience;
    }
    for (int t = 0; t < frames && r->tailAt < r->tailEnd; t++, r->tailAt++) {
        left[t] += r->tailLeft[r->tailAt];
        right[t] += r->tailRight[r->tailAt];
    }
    if (hold != before) atomic_store_explicit(&r->hold, hold, memory_order_release);
    r->gain = gain;
    measure(r, left, right, frames);
    atomic_store_explicit(&r->played, played, memory_order_release);
}
