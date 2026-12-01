#ifndef COMPANION_VNC_FRAME_SNAPSHOT_H
#define COMPANION_VNC_FRAME_SNAPSHOT_H

#include "CompanionVNCFramebufferBounds.h"
#include <CoreGraphics/CoreGraphics.h>
#include <mach/mach.h>
#include <string.h>

// The socket owner holds one complete immutable snapshot. A provider owns its
// private VM allocation until the last image (including a frozen OCR image)
// releases it. The decoder always writes to its own ordinary framebuffer.
enum { CompanionVNCFrameChunkBytes = 16 * 1024 };
typedef struct {
    CGDataProviderRef provider;
    const uint8_t *pixels;
    size_t bytes, dirtyChunks;
    int width, height;
    int lastLeft, lastTop, lastRight, lastBottom;
    uint8_t dirty[CompanionVNCFramebufferMaximumBytes / CompanionVNCFrameChunkBytes];
} CompanionVNCFrameSnapshot;

static inline void CompanionVNCFrameSnapshotReset(CompanionVNCFrameSnapshot *frame) {
    if (frame->provider) CGDataProviderRelease(frame->provider);
    memset(frame, 0, sizeof(*frame));
}

static inline size_t CompanionVNCFrameChunkCount(size_t bytes) {
    return (bytes + CompanionVNCFrameChunkBytes - 1) / CompanionVNCFrameChunkBytes;
}

static inline void CompanionVNCFrameMarkBytes(CompanionVNCFrameSnapshot *frame, size_t start, size_t end) {
    size_t limit = CompanionVNCFrameChunkCount(end);
    for (size_t i = start / CompanionVNCFrameChunkBytes; i < limit; i++) {
        if (!frame->dirty[i]) { frame->dirty[i] = 1; frame->dirtyChunks++; }
    }
}

static inline void CompanionVNCFrameMarkRect(CompanionVNCFrameSnapshot *frame, int x, int y, int w, int h) {
    if (!frame->provider) return;
    size_t chunks = CompanionVNCFrameChunkCount(frame->bytes);
    if (frame->dirtyChunks * 4 >= chunks) return; // Already taking the contiguous copy path.
    if (x < 0 || y < 0 || w <= 0 || h <= 0 || w > frame->width - x || h > frame->height - y) {
        frame->dirtyChunks = chunks;
        return;
    }
    // A tile background often encloses many subsequent fills. Its rows have
    // already been marked until the snapshot is published or reset.
    if (x >= frame->lastLeft && y >= frame->lastTop && x + w <= frame->lastRight && y + h <= frame->lastBottom) return;
    frame->lastLeft = x; frame->lastTop = y; frame->lastRight = x + w; frame->lastBottom = y + h;
    size_t rowBytes = (size_t)frame->width * 4;
    size_t start = (size_t)y * rowBytes + (size_t)x * 4;
    if (w == frame->width) {
        CompanionVNCFrameMarkBytes(frame, start, start + (size_t)h * rowBytes);
    } else {
        for (int row = 0; row < h; row++, start += rowBytes)
            CompanionVNCFrameMarkBytes(frame, start, start + (size_t)w * 4);
    }
}

static inline void CompanionVNCFrameReleasePixels(void *info, const void *data, size_t size) {
    (void)info;
    vm_deallocate(mach_task_self(), (vm_address_t)data, size);
}

// Returns a borrowed provider. A failed allocation leaves the old snapshot and
// outstanding damage intact for a later publication attempt.
static inline CGDataProviderRef CompanionVNCFrameUpdate(CompanionVNCFrameSnapshot *frame,
    const uint8_t *pixels, int width, int height, size_t *copiedBytes) {
    size_t bytes;
    *copiedBytes = 0;
    if (!pixels || !CompanionVNCFramebufferByteCount(width, height, &bytes)) return NULL;
    vm_size_t allocation = round_page(bytes);
    vm_address_t destination = 0;
    if (vm_allocate(mach_task_self(), &destination, allocation, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) return NULL;

    size_t chunks = CompanionVNCFrameChunkCount(bytes);
    // Map the previous private pages copy-on-write, then overwrite just the
    // dirty chunks. Dense motion is cheaper as a single contiguous memcpy.
    bool sparse = frame->provider && frame->width == width && frame->height == height
        && frame->dirtyChunks * 4 < chunks && vm_copy(mach_task_self(), (vm_address_t)frame->pixels,
            allocation, destination) == KERN_SUCCESS;
    uint8_t *result = (uint8_t *)destination;
    if (sparse) {
        for (size_t i = 0; i < chunks; i++) {
            if (!frame->dirty[i]) continue;
            size_t start = i * CompanionVNCFrameChunkBytes;
            size_t length = bytes - start < CompanionVNCFrameChunkBytes ? bytes - start : CompanionVNCFrameChunkBytes;
            memcpy(result + start, pixels + start, length);
            *copiedBytes += length;
        }
    } else {
        memcpy(result, pixels, bytes);
        *copiedBytes = bytes;
    }
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, result, bytes, CompanionVNCFrameReleasePixels);
    if (!provider) {
        vm_deallocate(mach_task_self(), destination, allocation);
        return NULL;
    }
    CompanionVNCFrameSnapshotReset(frame);
    frame->provider = provider;
    frame->pixels = result;
    frame->bytes = bytes;
    frame->width = width;
    frame->height = height;
    return provider;
}
#endif
