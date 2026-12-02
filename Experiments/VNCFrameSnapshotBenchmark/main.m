// On macOS, from the repository root:
// clang -O2 -fobjc-arc -I Native/VNC -framework Foundation -framework AppKit Experiments/VNCFrameSnapshotBenchmark/main.m -o /tmp/vnc-frames
// Run each combination in a fresh process: /tmp/vnc-frames legacy|current sparse|full
#import <AppKit/AppKit.h>
#import "CompanionVNCFrameSnapshot.h"
#import <time.h>

static const int width = 3840, height = 2160;
enum { warmup = 20, samples = 240 };

static int compareTime(const void *a, const void *b) {
    double left = *(const double *)a, right = *(const double *)b;
    return (left > right) - (left < right);
}

int main(int argc, const char *argv[]) {
    if (argc != 3 || (strcmp(argv[1], "legacy") && strcmp(argv[1], "current"))
        || (strcmp(argv[2], "full") && strcmp(argv[2], "sparse"))) return 2;
    bool legacy = !strcmp(argv[1], "legacy"), full = !strcmp(argv[2], "full");
    size_t bytes = (size_t)width * height * 4;
    uint8_t *pixels = calloc(1, bytes);
    assert(pixels);
    memset(pixels, 0x33, bytes);
    CompanionVNCFrameSnapshot snapshot = {0};
    NSImage * __attribute__((objc_precise_lifetime)) frozen = nil;
    NSImage * __attribute__((objc_precise_lifetime)) displayed = nil;
    double timings[samples];
    uint64_t totalBytes = 0;
    for (int i = 0; i < warmup + samples; i++) @autoreleasepool {
        bool dense = !i || full;
        int x = i * 193 % width, y = i * 151 % height;
        if (dense) memset(pixels, (i + 1) % 256, bytes);
        else pixels[((size_t)y * width + x) * 4] = (i + 1) % 256;
        uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        size_t copied = 0;
        CGDataProviderRef provider;
        if (legacy) {
            NSData *copy = [NSData dataWithBytes:pixels length:bytes];
            provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)copy);
            copied = bytes;
        } else {
            // A bitmap write and its completed update both report the destination.
            CompanionVNCFrameMarkRect(&snapshot, dense ? 0 : x, dense ? 0 : y, dense ? width : 1, dense ? height : 1);
            CompanionVNCFrameMarkRect(&snapshot, dense ? 0 : x, dense ? 0 : y, dense ? width : 1, dense ? height : 1);
            provider = CompanionVNCFrameUpdate(&snapshot, pixels, width, height, &copied);
        }
        assert(provider);
        CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
        CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, colors,
            kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaNoneSkipFirst,
            provider, NULL, false, kCGRenderingIntentDefault);
        assert(image);
        NSImage *next = [[NSImage alloc] initWithCGImage:image size:NSMakeSize(width, height)];
        CGImageRelease(image);
        CGColorSpaceRelease(colors);
        if (legacy) CGDataProviderRelease(provider);
        uint64_t duration = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
        displayed = next;
        if (!frozen) frozen = next;
        if (i >= warmup) {
            totalBytes += copied;
            timings[i - warmup] = duration / 1000000.;
        }
    }
    struct task_vm_info usage;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&usage, &count) == KERN_SUCCESS);

    // Read back both retained images after all mutations. Exclude readback's
    // temporary copies from publication timing and peak footprint above.
    for (NSImage *candidate in @[frozen, displayed]) {
        CGImageRef image = [candidate CGImageForProposedRect:NULL context:nil hints:nil];
        CFDataRef readback = CGDataProviderCopyData(CGImageGetDataProvider(image));
        assert(readback && CFDataGetLength(readback) == (CFIndex)bytes);
        const uint8_t *result = CFDataGetBytePtr(readback);
        if (candidate == frozen) {
            for (size_t i = 0; i < bytes; i++) assert(result[i] == 1);
        } else assert(!memcmp(result, pixels, bytes));
        CFRelease(readback);
    }
    qsort(timings, samples, sizeof(timings[0]), compareTime);
    printf("%s %s | %d samples | %llu explicit bytes/frame | p50 %.3f ms | p95 %.3f ms | peak footprint %.1f MiB\n",
        argv[1], argv[2], samples, totalBytes / samples, timings[samples / 2], timings[samples * 95 / 100],
        usage.ledger_phys_footprint_peak / (1024. * 1024.));
    CompanionVNCFrameSnapshotReset(&snapshot);
    free(pixels);
    return 0;
}
