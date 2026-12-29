#include <stdint.h>
#include <unistd.h>
#include <string.h>
#include <stdlib.h>
#include <pthread.h>
#include <mach-o/dyld.h>
#include <dlfcn.h>

extern void MSHookFunction(void *symbol, void *replace, void **result);

static uintptr_t slide = 0;
static volatile void *profile_state = 0;
static volatile void *wds_state = 0;
static volatile int ims_armed = 0;
static volatile int prep_req = 0;
static volatile int prep_done = 0;

/* QMI ServiceMsg/TLV helpers (same layout used by CommCenter on iOS 9.3.4) */
typedef void (*statesend_fn)(void *, void *);
static statesend_fn orig_statesend = 0;

struct RTlv { void **vt; uint8_t type; uint8_t pad; uint16_t len; uint8_t *data; };
struct RMsg { uint16_t msgid; uint16_t plen; uint32_t pad; void **begin; void **end; void **cap; };

static size_t rt_getsize(void *s) { struct RTlv *t = (struct RTlv *)s; return 3 + (size_t)t->len; }
static void rt_ser(void *s, uint8_t **pp) {
    struct RTlv *t = (struct RTlv *)s;
    uint8_t *p = *pp;
    p[0] = t->type; p[1] = t->len & 0xff; p[2] = (t->len >> 8) & 0xff;
    if (t->len) memcpy(p + 3, t->data, t->len);
    *pp = p + 3 + t->len;
}
static void rt_del(void *s) { (void)s; }
static void *rt_vt[4] = {0, (void *)rt_del, (void *)rt_getsize, (void *)rt_ser};

static struct RTlv *mk_tlv(uint8_t type, uint8_t *data, uint16_t len) {
    struct RTlv *t = (struct RTlv *)calloc(1, sizeof(*t));
    if (!t) return 0;
    t->vt = rt_vt; t->type = type; t->len = len; t->data = data;
    return t;
}

struct FakeDesc { unsigned long reserved; unsigned long size; const char *sig; unsigned long layout; };
struct FakeBlock { void *isa; uint32_t flags; uint32_t reserved; void *invoke; void *desc; };
static void resp_cb(void *blk, void *resp) { (void)blk; (void)resp; }
static struct FakeDesc resp_desc = {0, 0x20, "v16@?0rK13QMIServiceMsg8", 0};
static struct FakeBlock resp_block = {0, 0x50000000, 0, (void *)resp_cb, &resp_desc};

static int raw_send(uint16_t msgid, struct RTlv **tlvs, int n) {
    if (!wds_state) return -1;
    static struct RMsg m;
    static void *ptrs[16];
    if (n > 16) n = 16;
    m.msgid = msgid; m.plen = 0; m.pad = 0;
    m.begin = ptrs; m.end = ptrs + n; m.cap = ptrs + n;
    for (int i = 0; i < n; i++) ptrs[i] = tlvs[i];
    static unsigned char holder[0x30];
    memset(holder, 0, sizeof(holder));
    *(void **)(holder + 0x18) = (void *)wds_state;
    holder[0x28] = 1;
    ((void (*)(void *, void *, void *))(slide + 0x100638ddcUL))(holder, &m, &resp_block);
    return 0;
}

/* Rewrite CommCenter's IMS 3GPP/3GPP2 inline StartNetwork to profile 1 only. */
typedef void *(*tlvget_fn)(void *, int);
typedef void (*setp4_fn)(void *, void *, unsigned long, unsigned long, unsigned long);
static setp4_fn orig_setp4 = 0;

static void hk_setp4(void *self, void *req, unsigned long a2, unsigned long a3, unsigned long a4) {
    if (orig_setp4) orig_setp4(self, req, a2, a3, a4);
    unsigned char *r = (unsigned char *)req;
    void **beg = *(void ***)(r + 8);
    void **end = *(void ***)(r + 0x10);
    unsigned char *c0 = 0;
    if (beg && end && end > beg && (char *)end - (char *)beg <= 0x400) {
        for (void **pp = beg; pp < end; pp++) {
            void *t = *pp;
            if (t && ((unsigned char *)t)[8] == 0xc0) { c0 = (unsigned char *)t + 0x10; break; }
        }
    }
    if (!c0) return;
    char *apn = (char *)(c0 + 8);
    if (strncmp(apn, "ims", 3) && strncmp(apn, "IMS", 3)) return;

    tlvget_fn g19 = (tlvget_fn)(slide + 0x100979fe4UL);
    tlvget_fn g8 = (tlvget_fn)(slide + 0x100979c9cUL);
    unsigned char *p = (unsigned char *)g19(req, 0x19); if (p) *p = 6;
    p = (unsigned char *)g8(req, 0x31); if (p) *p = 1;
    p = (unsigned char *)g8(req, 0x32); if (p) *p = 0xff;

    beg = *(void ***)(r + 8);
    end = *(void ***)(r + 0x10);
    void **w = beg;
    for (void **pp = beg; pp < end; pp++) {
        void *t = *pp;
        if (t && ((unsigned char *)t)[8] == 0xc0) continue;
        *w++ = *pp;
    }
    *(void ***)(r + 0x10) = w;
    ims_armed = 1;
}

typedef void (*setp2_fn)(void *, void *, unsigned long, unsigned long, unsigned long);
static setp2_fn orig_setp2 = 0;
static void hk_setp2(void *self, void *req, unsigned long a2, unsigned long a3, unsigned long a4) {
    if (orig_setp2) orig_setp2(self, req, a2, a3, a4);
    unsigned char *r = (unsigned char *)req;
    void **beg = *(void ***)(r + 8);
    void **end = *(void ***)(r + 0x10);
    void **w = beg;
    for (void **pp = beg; pp < end; pp++) {
        void *t = *pp;
        if (t && ((unsigned char *)t)[8] == 0xc1) continue;
        *w++ = *pp;
    }
    *(void ***)(r + 0x10) = w;
}

/* Before each rewritten IMS StartNetwork, set profile 1 PCO+IMCN using the
 * ordinary WDS client state captured from CommCenter's initial profile message. */
static void *worker(void *arg) {
    (void)arg;
    for (;;) {
        while (!prep_req) usleep(20000);
        prep_req = 0;
        for (int i = 0; i < 100 && !profile_state; i++) usleep(50000);
        if (!profile_state) { prep_done = 1; continue; }
        wds_state = profile_state;
        static uint8_t id[2] = {0, 1};
        static uint8_t name[3] = {'I', 'M', 'S'};
        static uint8_t apn[3] = {'i', 'm', 's'};
        static uint8_t pdp = 3, one = 1;
        static struct RTlv *t[6];
        t[0] = mk_tlv(0x01, id, 2);
        t[1] = mk_tlv(0x10, name, 3);
        t[2] = mk_tlv(0x11, &pdp, 1);
        t[3] = mk_tlv(0x14, apn, 3);
        t[4] = mk_tlv(0x1f, &one, 1);
        t[5] = mk_tlv(0x22, &one, 1);
        raw_send(0x0028, t, 6);
        usleep(1500000);
        wds_state = 0;
        prep_done = 1;
    }
    return 0;
}

static void hk_statesend(void *state, void *proxy) {
    uint16_t id = 0;
    if (proxy) {
        void *msg = *(void **)((char *)proxy + 8);
        if (msg) id = *(uint16_t *)((char *)msg + 0xc);
    }
    uint32_t svc = state ? *(uint32_t *)((char *)state + 0x68) : 0;
    if (svc == 1 && state) {
        if (id == 0x28 && !profile_state) profile_state = state;
        if (id == 0x20 && ims_armed) {
            ims_armed = 0;
            prep_done = 0;
            prep_req = 1;
            for (int i = 0; i < 120 && !prep_done; i++) usleep(50000);
        }
    }
    if (orig_statesend) orig_statesend(state, proxy);
}

__attribute__((constructor)) static void init(void) {
    slide = _dyld_get_image_vmaddr_slide(0);
    MSHookFunction((void *)(slide + 0x1009692f8UL), (void *)hk_setp4, (void **)&orig_setp4);
    MSHookFunction((void *)(slide + 0x10096a3d0UL), (void *)hk_setp2, (void **)&orig_setp2);
    void *ss = dlsym(RTLD_DEFAULT, "_ZN3qmi6Client5State4sendERNS0_9SendProxyE");
    if (ss) MSHookFunction(ss, (void *)hk_statesend, (void **)&orig_statesend);
    pthread_t th;
    if (pthread_create(&th, 0, worker, 0) == 0) pthread_detach(th);
}
