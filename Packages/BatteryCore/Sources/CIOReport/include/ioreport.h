// Thin runtime-loaded wrapper over the private libIOReport (what powermetrics uses).
// Loaded with dlopen so the app keeps running (with power breakdown disabled)
// if Apple ever removes or changes it.
#ifndef CIOREPORT_H
#define CIOREPORT_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct ior_sampler ior_sampler;

/// True if libIOReport and every symbol we need could be resolved.
bool ior_available(void);

/// Subscribes to the given channel groups (e.g. "Energy Model"). NULL on failure.
ior_sampler *_Nullable ior_create(CFArrayRef _Nonnull groups);
void ior_destroy(ior_sampler *_Nullable s);

/// Takes a sample. Caller owns the result.
CFDictionaryRef _Nullable ior_sample(ior_sampler *_Nonnull s) CF_RETURNS_RETAINED;
/// Difference between two samples. Caller owns the result.
CFDictionaryRef _Nullable ior_delta(CFDictionaryRef _Nonnull older, CFDictionaryRef _Nonnull newer) CF_RETURNS_RETAINED;

/// Channel array inside a sample/delta (borrowed).
CFArrayRef _Nullable ior_channels(CFDictionaryRef _Nonnull sample) CF_RETURNS_NOT_RETAINED;

CFStringRef _Nullable ior_group(CFDictionaryRef _Nonnull ch) CF_RETURNS_NOT_RETAINED;
CFStringRef _Nullable ior_subgroup(CFDictionaryRef _Nonnull ch) CF_RETURNS_NOT_RETAINED;
CFStringRef _Nullable ior_name(CFDictionaryRef _Nonnull ch) CF_RETURNS_NOT_RETAINED;
CFStringRef _Nullable ior_unit(CFDictionaryRef _Nonnull ch) CF_RETURNS_NOT_RETAINED;
/// 1 = simple integer, 2 = state residency, 3 = histogram (IOReport formats).
int32_t ior_format(CFDictionaryRef _Nonnull ch);
int64_t ior_int_value(CFDictionaryRef _Nonnull ch);
int32_t ior_state_count(CFDictionaryRef _Nonnull ch);
CFStringRef _Nullable ior_state_name(CFDictionaryRef _Nonnull ch, int32_t index) CF_RETURNS_NOT_RETAINED;
int64_t ior_state_residency(CFDictionaryRef _Nonnull ch, int32_t index);

#endif
