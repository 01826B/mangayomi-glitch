#include <assert.h>
#include <vector>
#include "../lib/ffi/image_decoder.cpp"

int main(int argc, char** argv) {
    assert(argc == 2);
    const int width = 400, height = 20000;
    std::vector<unsigned char> pixels((size_t)width * height * 4, 0);
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            const size_t offset = ((size_t)y * width + x) * 4;
            pixels[offset + (y < height / 2 ? 0 : 2)] = 255;
            pixels[offset + 3] = 255;
        }
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap = CGBitmapContextCreate(pixels.data(), width, height,
        8, width * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    assert(bitmap);
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL,
        (const UInt8*)argv[1], strlen(argv[1]), false);
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL(url, CFSTR("public.png"), 1, NULL);
    assert(destination);
    CGImageDestinationAddImage(destination, image, NULL);
    assert(CGImageDestinationFinalize(destination));
    CFRelease(destination);
    CFRelease(url);
    CGImageRelease(image);
    CGContextRelease(bitmap);
    CGColorSpaceRelease(space);
    pixels.clear();
    pixels.shrink_to_fit();

    int w = 0, h = 0;
    ImageDecoderContext* decoder = init_decoder(argv[1], false, &w, &h);
    assert(decoder && w == width && h == height);
    assert(decoder->apple_ctx.cached_image == NULL);
    std::vector<unsigned char> top(100 * 100 * 4), bottom(top.size());
    assert(decode_region(decoder, 0, 0, 100, 100, 1, top.data()));
    assert(decode_region(decoder, 0, height - 100, 100, height, 1, bottom.data()));
    const size_t rasterWidth = CGImageGetWidth(decoder->apple_ctx.cached_image);
    const size_t rasterHeight = CGImageGetHeight(decoder->apple_ctx.cached_image);
    assert(rasterWidth * rasterHeight <= 8 * 1024 * 1024);
    assert(rasterWidth <= 8192 && rasterHeight <= 8192);
    assert(top[0] > 240 && top[2] < 15 && top[3] == 255);
    assert(bottom[2] > 240 && bottom[0] < 15 && bottom[3] == 255);
    assert(!decode_region(decoder, 0, 0, 400, 400, 0, top.data()));
    CGImageRef cached = decoder->apple_ctx.cached_image;
    assert(decode_region(decoder, 0, 0, 400, 400, 4, top.data()));
    assert(decoder->apple_ctx.cached_image == cached);
    free_decoder(decoder);
    puts("Apple image decoder: lazy metadata, bounded raster and crop coordinates passed");
}
