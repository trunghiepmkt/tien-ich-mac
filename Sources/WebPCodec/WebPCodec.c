// SPDX-License-Identifier: GPL-3.0-or-later
// Bản tiếng Việt "Tiện Ích Mac": cầu nối Swift -> libwebp.
#include "include/WebPCodec.h"
#include "vendor/webp/encode.h"

size_t tienich_webp_encode_rgba(const uint8_t *rgba, int width, int height, int stride,
                                float quality, int lossless, uint8_t **output) {
    if (!rgba || !output || width <= 0 || height <= 0 || stride < width * 4) return 0;
    *output = NULL;
    if (lossless) return WebPEncodeLosslessRGBA(rgba, width, height, stride, output);
    return WebPEncodeRGBA(rgba, width, height, stride, quality, output);
}

void tienich_webp_free(uint8_t *buffer) {
    if (buffer) WebPFree(buffer);
}
