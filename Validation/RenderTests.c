#define _POSIX_C_SOURCE 200809L
#include "KVRenderCore.h"
#include <assert.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

static void pauseMS(long ms) {
    struct timespec t = {0, ms * 1000000};
    nanosleep(&t, NULL);
}
static void edges(void) {
    float samples[20000] = {0};
    KVEdges e = kv_condition(NULL, 0, true, true);
    assert(!e.skip && !e.drop);
    e = kv_condition(samples, 20000, true, true);
    assert(e.longest == 20000 && !e.skip && !e.drop);
    // An internal pause is longer than either margin. Never remove it.
    samples[5300] = 0.00002f;
    samples[16999] = -0.25f;
    e = kv_condition(samples, 20000, false, false);
    assert(e.leading == 5300 && e.trailing == 3000 && e.longest == 11698);
    assert(!e.skip && !e.drop && !e.fadeIn && !e.fadeOut);
    e = kv_condition(samples, 20000, true, false);
    assert(e.skip == 2400 && e.drop == 0);
    e = kv_condition(samples, 20000, false, true);
    assert(e.skip == 0 && e.drop == 600);
    e = kv_condition(samples, 20000, true, true);
    assert(e.skip == 2400 && e.drop == 600);
    assert(samples[5300] == 0.00002f && samples[16999] == -0.25f);
    // Feed the retained interval through short writes and verify both ends.
    KVStream *s = kv_create(401);
    kv_begin(s, 1);
    size_t sent = e.skip, read = e.skip, end = 20000 - e.drop;
    for (;;) {
        float out[311];
        int64_t n = kv_write(s, 1, samples + sent, (uint32_t)(end-sent), true);
        assert(n >= 0);
        sent += (size_t)n;
        KVRead r = kv_render(s, out, 311, 0);
        for (uint32_t i=0; i<r.frames; ++i) assert(out[i] == samples[read++]);
        if (r.complete) break;
        assert(r.frames == 311);
    }
    KVStats stats;
    assert(kv_stats(s, 1, &stats) && stats.padding == 0 && read == end && sent == end);
    assert(stats.consumed == 17000 && stats.produced == stats.consumed);
    kv_destroy(s);
    samples[90] = NAN;
    samples[91] = INFINITY;
    samples[99] = 1.2f;
    e = kv_condition(samples, 20000, true, true);
    assert(e.invalid == 2 && e.overRange == 1 && !e.skip && !e.drop);
    assert(samples[90] == 0 && samples[91] == 0);
    for (int i=0; i<256; ++i) samples[i] = 0.8f;
    e = kv_condition(samples, 95, true, true);
    assert(!e.fadeIn && !e.fadeOut && samples[0] == 0.8f);
    e = kv_condition(samples, 256, false, false);
    assert(e.fadeIn && e.fadeOut && samples[0] == 0 && samples[255] == 0);
    for (int i=47; i<=208; ++i) assert(samples[i] == 0.8f);
    for (int i=1; i<48; ++i) {
        assert(samples[i] == samples[255-i] && samples[i] >= samples[i-1]);
        assert(samples[i] - samples[i-1] < 0.026f);
    }
    puts("Waveform margins, internal quiet, fades and partial-write conservation passed");
}

static void basic(void) {
    KVStream *s = kv_create(8);
    assert(s && !kv_create(0));
    float out[16], a[] = {1,2,3,4,5,6,7,8,9,10};
    assert(kv_render(s,out,4,0).stale);
    kv_begin(s,1);
    assert(kv_write(s,1,a,10,true)==8);
    assert(kv_write(s,1,a+8,2,true)==0);
    kv_prime(s,1,12,5000);
    assert(kv_render(s,out,5,0).frames==5 && out[4]==5);
    assert(kv_write(s,1,a+8,2,true)==2);
    KVRead r=kv_render(s,out,5,3);
    assert(r.complete && r.frames==5 && out[0]==6 && out[4]==10);
    assert(kv_render(s,out,5,3).complete);
    assert(kv_write(s,1,a,1,false)==-1);
    KVStats v;
    assert(kv_stats(s,1,&v) && v.produced==10 && v.consumed==10 && v.tail==0 && v.peak==8 && v.flags==3);
    assert(kv_current(s,r.generation));
    kv_begin(s,2);
    assert(!kv_current(s,r.generation));
    kv_end(s,1,true);
    assert(!kv_stats(s,1,&v) && kv_write(s,1,a,1,true)<0);
    assert(!kv_render(s,out,6,0).complete);
    assert(!kv_render(s,out,8,0).complete);
    assert(kv_write(s,2,NULL,2,false)==2);
    float bad[]={NAN, INFINITY, -INFINITY, 0.5f};
    assert(kv_write(s,2,bad,4,false)==4);
    kv_end(s,2,true);
    r=kv_render(s,out,11,0);
    assert(r.complete && r.frames==6 && out[5]==0.5f);
    for(int i=0;i<11;i++) if (i!=5) assert(out[i]==0);
    assert(kv_stats(s,2,&v) && v.pauses==2 && v.padding==14 && v.longestGap==14 && v.tail==5 && v.failed);
    kv_begin(s,3);
    kv_end(s,3,false);
    assert(kv_render(s,out,9,0).complete);
    kv_cancel(s);
    assert(kv_write(s,3,a,1,false)==-1);
#ifdef KV_TEST_STALL
    kv_mode(s,true);
    kv_begin(s,4);
    assert(!kv_render(s,out,2,0).complete);
    assert(kv_stats(s,4,&v) && v.stalls==1 && v.maxWaitNS>0 && v.padding==2 && !v.finished);
    assert(kv_write(s,4,a,2,true)==2);
    assert(kv_render(s,out,2,0).complete && out[1]==2);
#endif
    kv_destroy(s);
}

typedef struct { KVStream *stream; uint64_t generation; uint32_t total; } Job;
static void *producer(void *arg) {
    Job *j=arg;
    uint32_t offset=0;
    float samples[919];
    while (offset<j->total) {
        uint32_t count=1+(offset*19u+3)%919;
        if(count>j->total-offset) count=j->total-offset;
        for(uint32_t i=0;i<count;i++) samples[i]=(float)(offset+i+1);
        int64_t written=kv_write(j->stream,j->generation,samples,count,offset+count==j->total);
        assert(written>=0);
        if(!written) { pauseMS(1); continue; }
        offset+=(uint32_t)written;
        if(offset%11==0) pauseMS(1);
    }
    return NULL;
}

static void exercise(bool offline) {
    KVStream *s=kv_create(4001);
    kv_begin(s,44);
    kv_mode(s,offline);
    Job j={s,44,864000};
    pthread_t worker;
    assert(!pthread_create(&worker,NULL,producer,&j));
    float out[8192];
    uint32_t got=0, padding=0;
    for(unsigned i=0;;i++) {
        uint32_t count=1 + (i*997)%8192;
        KVRead r=kv_render(s,out,count,1);
        assert(!r.stale);
        for (uint32_t k=0;k<r.frames;k++) assert(out[k]==(float)(got+k+1));
        for (uint32_t k=r.frames;k<count;k++) assert(out[k]==0);
        got+=r.frames;
        if(r.complete) break;
        padding+=count-r.frames;
        if(!r.frames) pauseMS(1);
    }
    pthread_join(worker,NULL);
    KVStats stats;
    assert(kv_stats(s,44,&stats) && stats.finished && !stats.failed);
    assert(got==j.total && got==stats.produced && got==stats.consumed && padding==stats.padding);
    assert(!offline || !padding);
    printf("offline=%d ordered=%u backlog=%u padding=%u\n",offline,got,stats.peak,padding);
    kv_destroy(s);
}

static void *blockedReader(void *arg) {
    float out[256];
    KVRead r=kv_render(arg,out,256,0);
    assert(r.stale && !r.complete && r.frames==0);
    for(int i=0;i<256;i++) assert(!out[i]);
    return NULL;
}
static void *blockedPrime(void *arg) {
    kv_prime(arg,1,300,5000);
    return NULL;
}
static void interrupt(void) {
    KVStream *s=kv_create(300);
    kv_mode(s,true);
    kv_begin(s,1);
    assert(kv_write(s,1,NULL,20,false)==20);
    pthread_t a,b;
    assert(!pthread_create(&a,NULL,blockedReader,s));
    assert(!pthread_create(&b,NULL,blockedPrime,s));
    KVStats v;
    do { pauseMS(1); assert(kv_stats(s,1,&v)); } while(!v.waits);
    kv_begin(s,2);
    pthread_join(a,NULL);
    pthread_join(b,NULL);
    float one=1, out[2];
    assert(kv_write(s,2,&one,1,true)==1);
    assert(kv_render(s,out,2,0).complete && out[0]==1 && out[1]==0);
    kv_destroy(s);
}
// A prepared 36-second request in the production-size ring. A fast host
// can consume the entire request in one burst without inventing silence.
static void prepared(void) {
    KVStream *s = kv_create(64 * 24000);
    assert(s);
    kv_begin(s,7);
    Job j={s,7,864000};
    pthread_t worker;
    assert(!pthread_create(&worker,NULL,producer,&j));
    kv_prime(s,7,60 * 24000,8000);
    KVStats v;
    assert(kv_stats(s,7,&v) && v.finished && v.produced==j.total);
    uint32_t got=0;
    float out[1024];
    for (;;) {
        KVRead r=kv_render(s,out,1024,0);
        assert(!r.stale);
        for (uint32_t k=0;k<r.frames;k++) assert(out[k]==(float)(got+k+1));
        got+=r.frames;
        if (r.complete) break;
        assert(r.frames==1024);
    }
    pthread_join(worker,NULL);
    assert(kv_stats(s,7,&v) && !v.offline && v.padding==0 && v.consumed==j.total);
    assert(got==j.total && v.tail==1024-j.total%1024 && v.waits==0);
    kv_destroy(s);
    puts("Prepared 36-second request passed, zero underrun frames");
}

int main(void) {
    alarm(20);
    edges();
    basic();
    prepared();
    exercise(true);
    exercise(false);
    for(int i=0;i<100;i++) interrupt();
    puts("Render tests passed");
    return 0;
}
