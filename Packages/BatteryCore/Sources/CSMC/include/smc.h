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

/// Opens a connection to AppleSMC. Returns kIOReturnSuccess on success.
kern_return_t csmc_open(io_connect_t *conn);
void csmc_close(io_connect_t conn);

/// Looks up size/type of a key. `result` receives the SMC result byte (0 = OK, 0x84 = key not found).
kern_return_t csmc_key_info(io_connect_t conn, uint32_t key, SMCKeyInfo *info, uint8_t *result);

/// Reads up to 32 bytes. `outSize` receives the key's data size.
kern_return_t csmc_read(io_connect_t conn, uint32_t key, uint8_t out[32], uint32_t *outSize,
                        uint32_t *outType, uint8_t *result);

/// Writes `size` bytes. Requires root. Not used by the unprivileged app.
kern_return_t csmc_write(io_connect_t conn, uint32_t key, const uint8_t *data, uint32_t size,
                         uint8_t *result);

/// Total number of keys ("#KEY").
kern_return_t csmc_key_count(io_connect_t conn, uint32_t *count);

/// Key name at an index (for enumeration).
kern_return_t csmc_key_at_index(io_connect_t conn, uint32_t index, uint32_t *key, uint8_t *result);

/// Fail-safe for write tests: remembers one key's original bytes and installs
/// SIGINT/SIGTERM/SIGHUP/SIGQUIT handlers that write them back before exiting.
/// Call csmc_restore_now() on the normal exit path. SIGKILL cannot be caught.
void csmc_arm_restore(io_connect_t conn, uint32_t key, const uint8_t *original, uint32_t size);
/// Writes the armed original value back (once) and disarms. Returns the SMC result byte, 0 = OK.
uint8_t csmc_restore_now(void);

#endif
