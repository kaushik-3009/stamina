#include "ioreport.h"
#include <dlfcn.h>
#include <stdlib.h>

typedef struct __IOReportSubscriptionCF *IOReportSubscriptionRef;

static struct {
    bool tried, ok;
    CFDictionaryRef (*copyChannelsInGroup)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
    void (*mergeChannels)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
    IOReportSubscriptionRef (*createSubscription)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
    CFDictionaryRef (*createSamples)(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
    CFDictionaryRef (*createSamplesDelta)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
    CFStringRef (*getGroup)(CFDictionaryRef);
    CFStringRef (*getSubGroup)(CFDictionaryRef);
    CFStringRef (*getName)(CFDictionaryRef);
    CFStringRef (*getUnitLabel)(CFDictionaryRef);
    int32_t (*getFormat)(CFDictionaryRef);
    int64_t (*simpleGetInteger)(CFDictionaryRef, int32_t);
    int32_t (*stateGetCount)(CFDictionaryRef);
    CFStringRef (*stateGetName)(CFDictionaryRef, int32_t);
    int64_t (*stateGetResidency)(CFDictionaryRef, int32_t);
} L;

struct ior_sampler {
    IOReportSubscriptionRef sub;
    CFMutableDictionaryRef subscribed;
};

#define LOAD(field, sym) if (!(L.field = dlsym(h, sym))) return false;

static bool load(void) {
    if (L.tried) return L.ok;
    L.tried = true;
    void *h = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY);
    if (!h) return false;
    LOAD(copyChannelsInGroup, "IOReportCopyChannelsInGroup")
    LOAD(mergeChannels, "IOReportMergeChannels")
    LOAD(createSubscription, "IOReportCreateSubscription")
    LOAD(createSamples, "IOReportCreateSamples")
    LOAD(createSamplesDelta, "IOReportCreateSamplesDelta")
    LOAD(getGroup, "IOReportChannelGetGroup")
    LOAD(getSubGroup, "IOReportChannelGetSubGroup")
    LOAD(getName, "IOReportChannelGetChannelName")
    LOAD(getUnitLabel, "IOReportChannelGetUnitLabel")
    LOAD(getFormat, "IOReportChannelGetFormat")
    LOAD(simpleGetInteger, "IOReportSimpleGetIntegerValue")
    LOAD(stateGetCount, "IOReportStateGetCount")
    LOAD(stateGetName, "IOReportStateGetNameForIndex")
    LOAD(stateGetResidency, "IOReportStateGetResidency")
    L.ok = true;
    return true;
}

bool ior_available(void) { return load(); }

ior_sampler *ior_create(CFArrayRef groups) {
    if (!load() || CFArrayGetCount(groups) == 0) return NULL;
    CFDictionaryRef merged = NULL;
    for (CFIndex i = 0; i < CFArrayGetCount(groups); i++) {
        CFStringRef g = CFArrayGetValueAtIndex(groups, i);
        CFDictionaryRef chans = L.copyChannelsInGroup(g, NULL, 0, 0, 0);
        if (!chans) continue;
        if (!merged) merged = chans;
        else { L.mergeChannels(merged, chans, NULL); CFRelease(chans); }
    }
    if (!merged) return NULL;
    CFMutableDictionaryRef desired = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, merged);
    CFRelease(merged);

    ior_sampler *s = calloc(1, sizeof *s);
    s->sub = L.createSubscription(NULL, desired, &s->subscribed, 0, NULL);
    CFRelease(desired);
    if (!s->sub || !s->subscribed) { ior_destroy(s); return NULL; }
    return s;
}

void ior_destroy(ior_sampler *s) {
    if (!s) return;
    if (s->subscribed) CFRelease(s->subscribed);
    if (s->sub) CFRelease((CFTypeRef)s->sub);
    free(s);
}

CFDictionaryRef ior_sample(ior_sampler *s) { return L.createSamples(s->sub, s->subscribed, NULL); }
CFDictionaryRef ior_delta(CFDictionaryRef a, CFDictionaryRef b) { return L.createSamplesDelta(a, b, NULL); }

CFArrayRef ior_channels(CFDictionaryRef sample) {
    CFTypeRef v = CFDictionaryGetValue(sample, CFSTR("IOReportChannels"));
    return (v && CFGetTypeID(v) == CFArrayGetTypeID()) ? (CFArrayRef)v : NULL;
}

CFStringRef ior_group(CFDictionaryRef ch) { return L.getGroup(ch); }
CFStringRef ior_subgroup(CFDictionaryRef ch) { return L.getSubGroup(ch); }
CFStringRef ior_name(CFDictionaryRef ch) { return L.getName(ch); }
CFStringRef ior_unit(CFDictionaryRef ch) { return L.getUnitLabel(ch); }
int32_t ior_format(CFDictionaryRef ch) { return L.getFormat(ch); }
int64_t ior_int_value(CFDictionaryRef ch) { return L.simpleGetInteger(ch, 0); }
int32_t ior_state_count(CFDictionaryRef ch) { return L.stateGetCount(ch); }
CFStringRef ior_state_name(CFDictionaryRef ch, int32_t i) { return L.stateGetName(ch, i); }
int64_t ior_state_residency(CFDictionaryRef ch, int32_t i) { return L.stateGetResidency(ch, i); }
