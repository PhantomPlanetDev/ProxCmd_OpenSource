#include "NativeClient.h"
size_t fixture_capabilities(uint8_t *, size_t, uint8_t);
size_t fixture_response(uint8_t *, size_t, uint16_t, const uint8_t *, size_t, int8_t);
int fixture_valid_command(const uint8_t *, size_t);
int fixture_lz4_roundtrip(void);
