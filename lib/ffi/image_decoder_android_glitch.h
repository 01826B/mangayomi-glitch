#ifndef IMAGE_DECODER_ANDROID_GLITCH_H
#define IMAGE_DECODER_ANDROID_GLITCH_H

static bool glitch_android_predecode(ImageDecoderContext* ctx, int sample) {
    int w = ctx->width, h = ctx->height;
    if (sample < 1) sample = 1;
    int pw = w / sample, ph = h / sample;
    if (pw <= 0 || ph <= 0) return false;
    AImageDecoder* decoder = NULL;
    if (pAImageDecoder_createFromBuffer(ctx->android_mem.file_bytes, ctx->android_mem.file_size, &decoder) != 0 || !decoder) return false;
    pAImageDecoder_setAndroidBitmapFormat(decoder, 1);
    const unsigned char* b = ctx->android_mem.file_bytes;
    bool jpeg = ctx->android_mem.file_size >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
    size_t pre_stride = (size_t)pw * 4;
    size_t pre_size = pre_stride * (size_t)ph;
    unsigned char* out = NULL;
    if (jpeg && sample > 1) {
        if (pAImageDecoder_setTargetSize(decoder, pw, ph) == 0) {
            out = (unsigned char*)malloc(pre_size);
            if (out && pAImageDecoder_decodeImage(decoder, out, pre_stride, pre_size) != 0) {
                free(out);
                out = NULL;
            }
        }
    } else {
        size_t full_stride = (size_t)w * 4;
        size_t full_size = full_stride * (size_t)h;
        unsigned char* full = (unsigned char*)malloc(full_size);
        if (full && pAImageDecoder_decodeImage(decoder, full, full_stride, full_size) == 0) {
            if (sample == 1) {
                out = full;
                full = NULL;
            } else {
                out = (unsigned char*)malloc(pre_size);
                if (out) glitch_box_downsample_rgba(full, w, 0, 0, pw, ph, sample, out);
            }
        }
        free(full);
    }
    pAImageDecoder_delete(decoder);
    if (!out) return false;
    ctx->android_mem.full_rgba = out;
    ctx->android_mem.pre_sample = sample;
    ctx->android_mem.pre_w = pw;
    ctx->android_mem.pre_h = ph;
    return true;
}

static bool glitch_android_cached_region(ImageDecoderContext* ctx, int sample_size,
    int raw_left, int raw_top, int dest_width, int dest_height, unsigned char* out_rgba_buffer) {
    if (!ctx->android_mem.full_rgba && ctx->android_mem.pre_sample == 0) {
        if (!glitch_android_predecode(ctx, sample_size)) ctx->android_mem.pre_sample = -1;
    }
    if (ctx->android_mem.full_rgba && ctx->android_mem.pre_sample > 0 &&
        sample_size >= ctx->android_mem.pre_sample && sample_size % ctx->android_mem.pre_sample == 0) {
        int pre = ctx->android_mem.pre_sample;
        int f = sample_size / pre;
        int pl = raw_left / pre, pt = raw_top / pre;
        if (pl + dest_width * f <= ctx->android_mem.pre_w && pt + dest_height * f <= ctx->android_mem.pre_h) {
            glitch_box_downsample_rgba(ctx->android_mem.full_rgba, ctx->android_mem.pre_w, pl, pt, dest_width, dest_height, f, out_rgba_buffer);
            return true;
        }
    }

    return false;
}

#endif
