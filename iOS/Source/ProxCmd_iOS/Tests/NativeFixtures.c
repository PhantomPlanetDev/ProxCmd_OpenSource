#include "NativeFixtures.h"
#include "pm3_cmd.h"
#include "crc16.h"
#include <string.h>
#include "lz4frame.h"
int fixture_lz4_roundtrip(void) {
    const char input[] = "Native Iceman resource compression integrity";
    unsigned char encoded[256];
    char decoded[256];
    size_t encoded_size = LZ4F_compressFrame(encoded, sizeof(encoded), input, sizeof(input), NULL);
    if (LZ4F_isError(encoded_size)) return 0;
    LZ4F_dctx *context;
    if (LZ4F_isError(LZ4F_createDecompressionContext(&context, LZ4F_VERSION))) return 0;
    size_t decoded_size = sizeof(decoded);
    size_t consumed = encoded_size;
    size_t result = LZ4F_decompress(context, decoded, &decoded_size, encoded, &consumed, NULL);
    LZ4F_freeDecompressionContext(context);
    return result == 0 && consumed == encoded_size && decoded_size == sizeof(input) && !memcmp(input, decoded, sizeof(input));
}
size_t fixture_capabilities(uint8_t *bytes, size_t maximum, uint8_t version) {
    capabilities_t caps = {0};
    caps.version = version;
    caps.baudrate = 460800;
    caps.bigbuf_size = 40960;
    caps.via_fpc = true;
    caps.compiled_with_lf = true;
    caps.compiled_with_iso14443a = true;
    caps.compiled_with_iclass = true;
    caps.is_pm5 = true;
    caps.is_pm5_std_ant = true;
    caps.max_cmd_data_size = PM3_CMD_DATA_SIZE;
    caps.em_size = 4096;
    if (maximum < sizeof(caps)) return 0;
    memcpy(bytes, &caps, sizeof(caps));
    return sizeof(caps);
}
size_t fixture_response(uint8_t *bytes, size_t maximum, uint16_t command, const uint8_t *payload, size_t length, int8_t status) {
    size_t total = sizeof(PacketResponseNGPreamble) + length + sizeof(PacketResponseNGPostamble);
    if (maximum < total || length > PM3_CMD_DATA_SIZE) return 0;
    PacketResponseNGPreamble pre = {0};
    pre.magic = RESPONSENG_PREAMBLE_MAGIC;
    pre.ng = true;
    pre.length = length;
    pre.cmd = command;
    pre.status = status;
    memcpy(bytes, &pre, sizeof(pre));
    if (length) memcpy(bytes + sizeof(pre), payload, length);
    PacketResponseNGPostamble post = {.crc = RESPONSENG_POSTAMBLE_MAGIC};
    memcpy(bytes + sizeof(pre) + length, &post, sizeof(post));
    return total;
}
int fixture_valid_command(const uint8_t *bytes, size_t length) {
    if (length < sizeof(PacketCommandNGPreamble) + sizeof(PacketCommandNGPostamble)) return 0;
    PacketCommandNGPreamble pre;
    memcpy(&pre, bytes, sizeof(pre));
    if (pre.magic != COMMANDNG_PREAMBLE_MAGIC || length != sizeof(pre) + pre.length + 2) return 0;
    uint16_t post;
    memcpy(&post, bytes + length - 2, 2);
    if (post == COMMANDNG_POSTAMBLE_MAGIC) return 1;
    uint8_t first, second;
    compute_crc(CRC_14443_A, bytes, length - 2, &first, &second);
    return post == (first << 8) + second;
}
