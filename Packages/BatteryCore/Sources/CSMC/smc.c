#include "smc.h"
#include <string.h>

enum {
    kSMCUserClientMethod = 2,   // kSMCHandleYPCEvent
    kSMCCmdReadKey = 5,
    kSMCCmdWriteKey = 6,
    kSMCCmdGetKeyFromIndex = 8,
    kSMCCmdGetKeyInfo = 9,
};

_Static_assert(sizeof(SMCParamStruct) == 80, "SMCParamStruct must be 80 bytes");

static kern_return_t call(io_connect_t conn, SMCParamStruct *in, SMCParamStruct *out) {
    size_t outSize = sizeof(SMCParamStruct);
    return IOConnectCallStructMethod(conn, kSMCUserClientMethod, in, sizeof(SMCParamStruct), out,
                                     &outSize);
}

kern_return_t csmc_open(io_connect_t *conn) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return kIOReturnNotFound;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, conn);
    IOObjectRelease(service);
    return kr;
}

void csmc_close(io_connect_t conn) {
    if (conn) IOServiceClose(conn);
}

kern_return_t csmc_key_info(io_connect_t conn, uint32_t key, SMCKeyInfo *info, uint8_t *result) {
    SMCParamStruct in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = key;
    in.data8 = kSMCCmdGetKeyInfo;
    kern_return_t kr = call(conn, &in, &out);
    if (result) *result = out.result;
    if (kr == kIOReturnSuccess && info) *info = out.keyInfo;
    return kr;
}

kern_return_t csmc_read(io_connect_t conn, uint32_t key, uint8_t out_bytes[32], uint32_t *outSize,
                        uint32_t *outType, uint8_t *result) {
    SMCKeyInfo info;
    uint8_t r = 0;
    kern_return_t kr = csmc_key_info(conn, key, &info, &r);
    if (result) *result = r;
    if (kr != kIOReturnSuccess || r != 0) return kr;

    SMCParamStruct in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = key;
    in.keyInfo.dataSize = info.dataSize;
    in.data8 = kSMCCmdReadKey;
    kr = call(conn, &in, &out);
    if (result) *result = out.result;
    if (kr != kIOReturnSuccess) return kr;

    uint32_t size = info.dataSize > 32 ? 32 : info.dataSize;
    memcpy(out_bytes, out.bytes, size);
    if (outSize) *outSize = size;
    if (outType) *outType = info.dataType;
    return kr;
}

kern_return_t csmc_write(io_connect_t conn, uint32_t key, const uint8_t *data, uint32_t size,
                         uint8_t *result) {
    SMCKeyInfo info;
    uint8_t r = 0;
    kern_return_t kr = csmc_key_info(conn, key, &info, &r);
    if (result) *result = r;
    if (kr != kIOReturnSuccess || r != 0) return kr;
    if (size != info.dataSize || size > 32) return kIOReturnBadArgument;

    SMCParamStruct in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = key;
    in.data8 = kSMCCmdWriteKey;
    in.keyInfo.dataSize = size;
    memcpy(in.bytes, data, size);
    kr = call(conn, &in, &out);
    if (result) *result = out.result;
    return kr;
}

kern_return_t csmc_key_count(io_connect_t conn, uint32_t *count) {
    uint8_t bytes[32] = {0};
    uint32_t size = 0, type = 0;
    uint8_t r = 0;
    // '#KEY'
    kern_return_t kr = csmc_read(conn, ('#' << 24) | ('K' << 16) | ('E' << 8) | 'Y', bytes, &size, &type, &r);
    if (kr != kIOReturnSuccess) return kr;
    if (r != 0 || size < 4) return kIOReturnError;
    *count = ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | bytes[3];
    return kr;
}

kern_return_t csmc_key_at_index(io_connect_t conn, uint32_t index, uint32_t *key, uint8_t *result) {
    SMCParamStruct in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.data8 = kSMCCmdGetKeyFromIndex;
    in.data32 = index;
    kern_return_t kr = call(conn, &in, &out);
    if (result) *result = out.result;
    if (kr == kIOReturnSuccess && key) *key = out.key;
    return kr;
}

// MARK: - Restore-on-signal fail-safe

#include <signal.h>
#include <unistd.h>

static volatile sig_atomic_t g_armed = 0;
static io_connect_t g_restore_conn = 0;
static uint32_t g_restore_key = 0;
static uint8_t g_restore_bytes[32];
static uint32_t g_restore_size = 0;

uint8_t csmc_restore_now(void) {
    if (!g_armed) return 0;
    g_armed = 0;
    uint8_t result = 0xFF;
    csmc_write(g_restore_conn, g_restore_key, g_restore_bytes, g_restore_size, &result);
    return result;
}

static void restore_and_exit(int sig) {
    csmc_restore_now();
    static const char msg[] = "\nrestored original SMC value after signal\n";
    write(STDERR_FILENO, msg, sizeof msg - 1);
    _exit(128 + sig);
}

void csmc_arm_restore(io_connect_t conn, uint32_t key, const uint8_t *original, uint32_t size) {
    if (size > 32) size = 32;
    g_restore_conn = conn;
    g_restore_key = key;
    memcpy(g_restore_bytes, original, size);
    g_restore_size = size;
    g_armed = 1;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = restore_and_exit;
    sigemptyset(&sa.sa_mask);
    int sigs[] = {SIGINT, SIGTERM, SIGHUP, SIGQUIT};
    for (unsigned i = 0; i < sizeof sigs / sizeof sigs[0]; i++) sigaction(sigs[i], &sa, NULL);
}
