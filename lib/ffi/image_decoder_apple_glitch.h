#ifndef IMAGE_DECODER_APPLE_GLITCH_H
#define IMAGE_DECODER_APPLE_GLITCH_H

static bool glitch_apple_prepare(ImageDecoderContext* ctx, int sample_size) {
    if (sample_size <= 0) return false;
    int raster_sample = sample_size;
    while ((int64_t)(ctx->width / raster_sample) * (ctx->height / raster_sample) > 8 * 1024 * 1024 ||
           ctx->width / raster_sample > 8192 || ctx->height / raster_sample > 8192) {
        raster_sample *= 2;
    }
    int max_dimension = (ctx->width > ctx->height ? ctx->width : ctx->height) / raster_sample;
    if (max_dimension < 1) return false;
    if (!ctx->apple_ctx.cached_image || ctx->apple_ctx.cached_max_dimension < max_dimension) {
        if (ctx->apple_ctx.cached_image) CGImageRelease(ctx->apple_ctx.cached_image);
        ctx->apple_ctx.cached_image = NULL;
        CFNumberRef size = CFNumberCreate(NULL, kCFNumberIntType, &max_dimension);
        const void* keys[] = {kCGImageSourceCreateThumbnailFromImageAlways,
                              kCGImageSourceThumbnailMaxPixelSize,
                              kCGImageSourceShouldCacheImmediately};
        const void* values[] = {kCFBooleanTrue, size, kCFBooleanTrue};
        CFDictionaryRef options = CFDictionaryCreate(NULL, keys, values, 3,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        ctx->apple_ctx.cached_image = CGImageSourceCreateThumbnailAtIndex(ctx->apple_ctx.source, 0, options);
        CFRelease(options);
        CFRelease(size);
        ctx->apple_ctx.cached_max_dimension = max_dimension;
    }
    return true;
}

static CGRect glitch_apple_crop_rect(ImageDecoderContext* ctx, CGImageRef full_image,
    int raw_left, int raw_top, int raw_right, int raw_bottom) {
    const double scale_x = (double)CGImageGetWidth(full_image) / ctx->width;
    const double scale_y = (double)CGImageGetHeight(full_image) / ctx->height;
    return CGRectMake(raw_left * scale_x, raw_top * scale_y,
        (raw_right - raw_left) * scale_x, (raw_bottom - raw_top) * scale_y);
}

#endif
