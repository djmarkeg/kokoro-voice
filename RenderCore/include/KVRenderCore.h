#ifndef KV_RENDER_CORE_H
#define KV_RENDER_CORE_H
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

// One audio unit, one render consumer. All counts are mono frames.
typedef struct KVStream KVStream;
typedef struct {
    uint32_t frames;
    bool complete;
    bool stale;
    uint64_t generation;
} KVRead;
typedef struct {
    uint64_t produced, consumed, pauses, padding, longestGap, tail;
    uint64_t calls, waits, stalls, maxWaitNS, firstPullNS, firstSpeechNS, finalNS, elapsedNS;
    uint32_t flags, peak;
    bool offline, finished, failed;
} KVStats;

typedef struct {
    size_t leading, trailing, longest, skip, drop, invalid, overRange;
    bool fadeIn, fadeOut;
} KVEdges;

// Operates on a complete mono 24 kHz model phrase, before enqueueing.
KVEdges kv_condition(float *samples, size_t count, bool opening, bool closing);
KVStream *kv_create(uint32_t capacity);
void kv_destroy(KVStream *stream);
void kv_mode(KVStream *stream, bool offline);
// Serialise begin/cancel on the control thread. Never call begin from render.
void kv_begin(KVStream *stream, uint64_t generation);
void kv_cancel(KVStream *stream);
// Nonblocking producer. NULL samples represent an intentional pause.
// Returns -1 if abandoned, 0 for backpressure, otherwise the accepted count.
int64_t kv_write(KVStream *stream, uint64_t generation, const float *samples,
                 uint32_t count, bool last);
void kv_end(KVStream *stream, uint64_t generation, bool failed);
void kv_prime(KVStream *stream, uint64_t generation, uint32_t target, uint32_t budgetMS);
bool kv_stats(KVStream *stream, uint64_t generation, KVStats *result);
bool kv_current(KVStream *stream, uint64_t generation);
KVRead kv_render(KVStream *stream, float *output, uint32_t count, uint32_t flags);
#endif
