#ifndef IMAGE_DECODER_GLITCH_H
#define IMAGE_DECODER_GLITCH_H

#include <stddef.h>
#include <string.h>

static inline void glitch_box_downsample_rgba(
    const unsigned char* src, int src_w,
    int left, int top, int dest_w, int dest_h, int sample,
    unsigned char* dst) {
    if (sample <= 1) {
        for (int dy = 0; dy < dest_h; dy++) {
            const unsigned char* src_row = src + ((size_t)(top + dy) * src_w + left) * 4;
            memcpy(dst + (size_t)dy * dest_w * 4, src_row, (size_t)dest_w * 4);
        }
        return;
    }
    const unsigned int area = (unsigned int)(sample * sample);
    const unsigned int half = area / 2;
    for (int dy = 0; dy < dest_h; dy++) {
        unsigned char* dst_row = dst + (size_t)dy * dest_w * 4;
        const unsigned char* block_row = src + ((size_t)(top + dy * sample) * src_w + left) * 4;
        for (int dx = 0; dx < dest_w; dx++) {
            unsigned int r = 0, g = 0, b = 0, a = 0;
            const unsigned char* block = block_row + (size_t)dx * sample * 4;
            for (int sy = 0; sy < sample; sy++) {
                const unsigned char* p = block + (size_t)sy * src_w * 4;
                for (int sx = 0; sx < sample; sx++) {
                    r += p[0]; g += p[1]; b += p[2]; a += p[3];
                    p += 4;
                }
            }
            unsigned char* o = dst_row + (size_t)dx * 4;
            o[0] = (unsigned char)((r + half) / area);
            o[1] = (unsigned char)((g + half) / area);
            o[2] = (unsigned char)((b + half) / area);
            o[3] = (unsigned char)((a + half) / area);
        }
    }
}

#endif
