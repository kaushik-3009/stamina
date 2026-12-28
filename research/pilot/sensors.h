// Minimal client for the AppleSMC IOKit user client.
// Struct layout must match the kernel's SMCParamStruct (80 bytes).
#ifndef CSMC_SMC_H
#define CSMC_SMC_H

#include <stdint.h>
#include <IOKit/IOKitLib.h>

typedef struct {
    uint8_t  major;
    uint8_t  minor;
    uint8_t  build;
    uint8_t  reserved;
    uint16_t release;
} SMCVersion;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t  dataAttributes;
} SMCKeyInfo;

typedef struct {
    uint32_t      key;
    SMCVersion    vers;
    SMCPLimitData pLimitData;
    SMCKeyInfo    keyInfo;
    uint8_t       result;
    uint8_t       status;
    uint8_t       data8;
    uint32_t      data32;
    uint8_t       bytes[32];
} SMCParamStruct;

// Read-only subset of the CSMC protocol. No control commands.
_Static_assert(sizeof(SMCParamStruct) == 80, "unexpected SMC ABI");
static inline int sensorRead(io_connect_t conn, uint32_t key, uint32_t *value, uint32_t *type) {
    SMCParamStruct request = {.key=key, .data8=9}, reply = {0};
    size_t n = sizeof(reply);
    if (IOConnectCallStructMethod(conn, 2, &request, sizeof(request), &reply, &n)
        || n != sizeof(reply) || reply.result) return 0;
    uint32_t size = reply.keyInfo.dataSize;
    if (!size || size > sizeof(*value)) return 0;
    *type = reply.keyInfo.dataType;
    request.keyInfo.dataSize = size;
    request.data8 = 5;
    if (IOConnectCallStructMethod(conn, 2, &request, sizeof(request), &reply, &n)
        || n != sizeof(reply) || reply.result) return 0;
    *value = 0;
    __builtin_memcpy(value, reply.bytes, size);
    return size;
}
#endif
