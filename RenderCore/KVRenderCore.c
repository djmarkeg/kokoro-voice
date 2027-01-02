#ifdef __APPLE__
#define _DARWIN_C_SOURCE 1
#endif
#define _POSIX_C_SOURCE 200809L
#include "include/KVRenderCore.h"
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2 && ATOMIC_BOOL_LOCK_FREE == 2 &&
               ATOMIC_INT_LOCK_FREE == 2, "Requires lock-free audio counters");

// Only control and producer code take the mutex, except for an expressly
// offline host waiting for the next block. The ring belongs to the AU for
// its entire lifetime. The producer publishes samples and EOF in one store.
#ifndef KV_STALL_NS
#define KV_STALL_NS UINT64_C(5000000000)
#endif
#define END_BIT (UINT64_C(1) << 63)
struct KVStream {
    pthread_mutex_t lock;
    pthread_cond_t data;
    _Atomic bool offline, reading;
    _Atomic uint64_t generation, published, consumed;
    _Atomic uint64_t padding, longest, tail, calls, waits, firstPull, firstSpeech, final, stalls, maxWaitNS;
    _Atomic uint32_t flags;
    uint64_t started, pauses, gap;
    _Atomic uint64_t firstAudio;
    bool failed;
    uint32_t capacity, peak;
    float samples[];
};

// Producer only. A near-zero run can be anywhere in a phrase. Only the
// actual outer margins of a request qualify for conservative shortening.
KVEdges kv_condition(float *x, size_t n, bool opening, bool closing) {
    KVEdges e = {0};
    if (!x || !n) return e;
    const float threshold = 0.00001f; // -100 dBFS
    const size_t guard = 2400, limit = 2400; // keep 100 ms, remove at most 100 ms at 24 kHz
    size_t run = 0;
    for (size_t i = 0; i < n; ++i) {
        if (!isfinite(x[i])) {
            ++e.invalid;
            x[i] = 0;
        }
        if (fabsf(x[i]) > 1.0f) ++e.overRange;
        run = fabsf(x[i]) < threshold ? run + 1 : 0;
        if (run == i + 1) e.leading = run;
        if (run > e.longest) e.longest = run;
    }
    e.trailing = run;
    if (e.leading == n) return e;
    if (!e.invalid && opening && e.leading > guard) {
        e.skip = e.leading - guard;
        if (e.skip > limit) e.skip = limit;
    }
    if (!e.invalid && closing && e.trailing > guard) {
        e.drop = e.trailing - guard;
        if (e.drop > limit) e.drop = limit;
    }
    // Smooth only an exposed non-zero endpoint. No overlap or removal of
    // interior samples. Never run this on individual ring writes or pulls.
    size_t first = e.skip, last = n - e.drop - 1;
    if (last - first + 1 < 96) return e;
    e.fadeIn = fabsf(x[first]) >= threshold;
    e.fadeOut = fabsf(x[last]) >= threshold;
    if (e.fadeIn || e.fadeOut) {
        for (size_t i = 0; i < 48; ++i) {
            float u = (float)i / 47.0f;
            float gain = u * u * (3.0f - 2.0f * u);
            if (e.fadeIn) x[first + i] *= gain;
            if (e.fadeOut) x[last - i] *= gain;
        }
    }
    return e;
}

static uint64_t nowNS(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

// Use relative time on Darwin so wall clock adjustments cannot extend waits.
static int waitData(KVStream *s, uint64_t ns) {
    struct timespec t;
#ifdef __APPLE__
    t.tv_sec = (time_t)(ns / 1000000000);
    t.tv_nsec = (long)(ns % 1000000000);
    return pthread_cond_timedwait_relative_np(&s->data, &s->lock, &t);
#else
    clock_gettime(CLOCK_REALTIME, &t);
    ns += t.tv_nsec;
    t.tv_sec += (time_t)(ns / 1000000000);
    t.tv_nsec = (long)(ns % 1000000000);
    return pthread_cond_timedwait(&s->data, &s->lock, &t);
#endif
}

KVStream *kv_create(uint32_t capacity) {
    if (!capacity) return NULL;
    KVStream *s = calloc(1, sizeof(*s) + sizeof(float) * (size_t)capacity);
    if (!s) return NULL;
    if (pthread_mutex_init(&s->lock, NULL)) { free(s); return NULL; }
    if (pthread_cond_init(&s->data, NULL)) {
        pthread_mutex_destroy(&s->lock);
        free(s);
        return NULL;
    }
    s->capacity = capacity;
    return s;
}

void kv_destroy(KVStream *s) {
    if (!s) return;
    pthread_cond_destroy(&s->data);
    pthread_mutex_destroy(&s->lock);
    free(s);
}

void kv_mode(KVStream *s, bool offline) {
    pthread_mutex_lock(&s->lock);
    s->offline = offline;
    pthread_cond_broadcast(&s->data);
    pthread_mutex_unlock(&s->lock);
}

void kv_cancel(KVStream *s) {
    pthread_mutex_lock(&s->lock);
    s->generation = 0;
    pthread_cond_broadcast(&s->data);
    pthread_mutex_unlock(&s->lock);
}

void kv_begin(KVStream *s, uint64_t g) {
    kv_cancel(s);
    // A render that already acquired the previous generation must finish
    // before we reuse storage. New readers see zero and cannot touch it.
    while (s->reading) {
        struct timespec t = {0, 100000};
        nanosleep(&t, NULL);
    }
    pthread_mutex_lock(&s->lock);
    s->started = nowNS();
    s->firstAudio = UINT64_MAX;
    s->pauses = s->gap = s->peak = 0;
    s->failed = false;
    s->published = 0;
    s->consumed = 0;
    s->padding = 0;
    s->longest = 0;
    s->tail = 0;
    s->calls = 0;
    s->waits = 0;
    s->stalls = 0;
    s->maxWaitNS = 0;
    s->flags = 0;
    s->firstPull = 0;
    s->firstSpeech = 0;
    s->final = 0;
    s->generation = g;
    pthread_mutex_unlock(&s->lock);
}

int64_t kv_write(KVStream *s, uint64_t g, const float *src, uint32_t count, bool last) {
    pthread_mutex_lock(&s->lock);
    uint64_t w = s->published;
    if (!g || s->generation != g || (w & END_BIT)) {
        pthread_mutex_unlock(&s->lock);
        return -1;
    }
    uint32_t used = (uint32_t)(w - s->consumed);
    uint32_t n = s->capacity - used;
    if (n > count) n = count;
    if (n) {
        uint32_t at = (uint32_t)(w % s->capacity);
        if (src && s->firstAudio == UINT64_MAX) s->firstAudio = w;
        if (!src) s->pauses += n;
        for (uint32_t i = 0; i < n; ++i) {
            s->samples[at] = src && isfinite(src[i]) ? src[i] : 0;
            if (++at == s->capacity) at = 0;
        }
        if (used + n > s->peak) s->peak = used + n;
    }
    bool done = last && n == count;
    if (n || done) {
        s->published = (w + n) | (done ? END_BIT : 0);
        pthread_cond_broadcast(&s->data);
    }
    pthread_mutex_unlock(&s->lock);
    return n;
}

void kv_end(KVStream *s, uint64_t g, bool failed) {
    pthread_mutex_lock(&s->lock);
    if (g && s->generation == g && !(s->published & END_BIT)) {
        s->failed = failed;
        s->published |= END_BIT;
        pthread_cond_broadcast(&s->data);
    }
    pthread_mutex_unlock(&s->lock);
}

// Request thread only. Release on EOF, sufficient material, capacity,
// cancellation or the safety budget. A leading pause alone is not speech.
void kv_prime(KVStream *s, uint64_t g, uint32_t target, uint32_t budgetMS) {
    uint64_t until = nowNS() + (uint64_t)budgetMS * 1000000;
    pthread_mutex_lock(&s->lock);
    while (g && s->generation == g) {
        uint64_t end = s->published, now = nowNS();
        if ((end & END_BIT) || end - s->consumed == s->capacity || now >= until) break;
        if (s->firstAudio < end && (s->offline || end >= target)) break;
        if (waitData(s, until - now)) break;
    }
    pthread_mutex_unlock(&s->lock);
}

bool kv_stats(KVStream *s, uint64_t g, KVStats *v) {
    pthread_mutex_lock(&s->lock);
    bool valid = g && s->generation == g;
    if (valid) {
        *v = (KVStats){
            .produced = s->published & ~END_BIT, .consumed = s->consumed,
            .pauses = s->pauses, .padding = s->padding, .longestGap = s->longest,
            .tail = s->tail, .calls = s->calls, .waits = s->waits, .stalls = s->stalls, .maxWaitNS = s->maxWaitNS,
            .firstPullNS = s->firstPull, .firstSpeechNS = s->firstSpeech,
            .finalNS = s->final, .elapsedNS = nowNS() - s->started,
            .flags = s->flags, .peak = s->peak, .offline = s->offline,
            .finished = (s->published & END_BIT) != 0, .failed = s->failed
        };
    }
    pthread_mutex_unlock(&s->lock);
    return valid;
}

static bool waitOffline(KVStream *s, uint64_t g, uint64_t prior) {
    pthread_mutex_lock(&s->lock);
    // A host can serialise cancellation behind a render. Bound each wait,
    // but never discard pending speech or signal false EOF on a slow part.
    const uint64_t start = nowNS(), until = start + KV_STALL_NS;
    bool ready = true;
    while (s->offline && s->generation == g && s->published == prior) {
        ++s->waits;
        uint64_t now = nowNS();
        int status = now < until ? waitData(s, until - now) : ETIMEDOUT;
        if (status && s->offline && s->generation == g && s->published == prior) {
            ++s->stalls;
            ready = false;
            break;
        }
    }
    const uint64_t elapsed = nowNS() - start;
    if (elapsed > s->maxWaitNS) s->maxWaitNS = elapsed;
    pthread_mutex_unlock(&s->lock);
    return ready;
}

bool kv_current(KVStream *s, uint64_t g) {
    return g && s->generation == g;
}

KVRead kv_render(KVStream *s, float *out, uint32_t count, uint32_t flags) {
    uint64_t g = s->generation;
    KVRead result = {0, false, true, 0};
    if (!g || atomic_exchange(&s->reading, true)) {
        memset(out, 0, sizeof(float) * count);
        return result;
    }
    if (g != s->generation) goto leave;
    result.stale = false;
    result.generation = g;
    if (!s->calls++) s->firstPull = nowNS() - s->started;
    s->flags |= flags;
    uint64_t r = s->consumed;
    for (;;) {
        uint64_t state = s->published;
        uint64_t end = state & ~END_BIT;
        if (end == r && (state & END_BIT)) {
            result.complete = true;
            break;
        }
        if (result.frames == count || g != s->generation) break;
        if (end == r) {
            if (!s->offline) break;
            if (!waitOffline(s, g, state)) break;
            continue;
        }
        uint32_t at = (uint32_t)(r % s->capacity);
        uint32_t n = s->capacity - at;
        if (n > end - r) n = (uint32_t)(end - r);
        if (n > count - result.frames) n = count - result.frames;
        memcpy(out + result.frames, s->samples + at, sizeof(float) * n);
        r += n;
        result.frames += n;
        if (!s->firstSpeech && r > s->firstAudio) s->firstSpeech = nowNS() - s->started;
        s->consumed = r;
    }
    if (result.frames) s->gap = 0;
    uint32_t missing = count - result.frames;
    if (result.complete) {
        if (!s->final) {
            s->tail = missing;
            s->final = nowNS() - s->started;
        }
    } else if (missing) {
        s->padding += missing;
        s->gap += missing;
        if (s->gap > s->longest) s->longest = s->gap;
    }
leave:
    if (g != s->generation) result = (KVRead){0, false, true, 0};
    if (result.frames < count)
        memset(out + result.frames, 0, sizeof(float) * (count - result.frames));
    s->reading = false;
    return result;
}
