// SPDX-License-Identifier: GPL-3.0-or-later
// Bản tiếng Việt "Tiện Ích Mac": mã hoá WebP qua libwebp (BSD, vendor/).
#ifndef TIENICH_WEBP_CODEC_H
#define TIENICH_WEBP_CODEC_H

#include <stddef.h>
#include <stdint.h>

/// Mã hoá ảnh RGBA 8 bit (KHÔNG nhân trước alpha) ra WebP.
/// quality 0–100; lossless != 0 thì nén không mất dữ liệu.
/// Trả về số byte (0 = lỗi); *output phải giải phóng bằng tienich_webp_free.
size_t tienich_webp_encode_rgba(const uint8_t *rgba, int width, int height, int stride,
                                float quality, int lossless, uint8_t **output);
void tienich_webp_free(uint8_t *buffer);

#endif
