#include "FrameRing.h"

#import <IOSurface/IOSurfaceObjC.h>
#import <Metal/Metal.h>

namespace plume {

namespace {

id<MTLDevice> Device() {
  static id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  return device;
}

id<MTLCommandQueue> Queue() {
  static id<MTLCommandQueue> queue = [Device() newCommandQueue];
  return queue;
}

id<MTLTexture> Texture(IOSurfaceRef surface) {
  MTLTextureDescriptor* descriptor =
      [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                         width:IOSurfaceGetWidth(surface)
                                                        height:IOSurfaceGetHeight(surface)
                                                     mipmapped:NO];
  descriptor.usage = MTLTextureUsageShaderRead;
  descriptor.storageMode = MTLStorageModeShared;
  return [Device() newTextureWithDescriptor:descriptor iosurface:surface plane:0];
}

}  // namespace

FrameRing::FrameRing() = default;

FrameRing::~FrameRing() {
  Reset();
}

void FrameRing::Reset() {
  for (IOSurfaceRef& surface : surfaces_) {
    if (surface) {
      CFRelease(surface);
      surface = nullptr;
    }
  }
  sent_.fill(false);
  width_ = 0;
  height_ = 0;
  next_ = 0;
}

bool FrameRing::Prepare(size_t width, size_t height) {
  if (width == width_ && height == height_ && surfaces_[0]) {
    return true;
  }
  Reset();
  NSDictionary* properties = @{
    (id)kIOSurfaceWidth : @(width),
    (id)kIOSurfaceHeight : @(height),
    (id)kIOSurfaceBytesPerElement : @4,
    (id)kIOSurfacePixelFormat : @(static_cast<uint32_t>('BGRA')),
  };
  for (IOSurfaceRef& surface : surfaces_) {
    surface = IOSurfaceCreate((__bridge CFDictionaryRef)properties);
    if (!surface) {
      Reset();
      return false;
    }
  }
  width_ = width;
  height_ = height;
  return true;
}

int FrameRing::Copy(IOSurfaceRef source, bool& fresh) {
  fresh = false;
  if (!source || !Device()) {
    return -1;
  }
  const size_t width = IOSurfaceGetWidth(source);
  const size_t height = IOSurfaceGetHeight(source);
  // Bound each ring before allocating. Permit an 8K display and padded BGRA rows.
  const size_t stride = IOSurfaceGetBytesPerRow(source);
  const size_t allocation = IOSurfaceGetAllocSize(source);
  if (!width || !height || width > 16384 || height > 16384 || width * height > 36'000'000 ||
      IOSurfaceGetPlaneCount(source) != 0 || IOSurfaceGetPixelFormat(source) != 'BGRA' ||
      IOSurfaceGetBytesPerElement(source) != 4 || stride < width * 4 || stride > width * 4 + 4096 ||
      allocation < stride * height || allocation > 160 * 1024 * 1024 || !Prepare(width, height)) {
    return -1;
  }
  const int slot = next_;
  next_ = (next_ + 1) % kSlots;

  @autoreleasepool {
    id<MTLTexture> from = Texture(source);
    id<MTLTexture> to = Texture(surfaces_[slot]);
    id<MTLCommandBuffer> buffer = [Queue() commandBuffer];
    id<MTLBlitCommandEncoder> blit = [buffer blitCommandEncoder];
    if (!from || !to || !buffer || !blit) {
      return -1;
    }
    [blit copyFromTexture:from toTexture:to];
    [blit endEncoding];
    [buffer commit];
    // Chromium reclaims its surface when OnAcceleratedPaint returns, so the copy must finish first.
    [buffer waitUntilCompleted];
    if (buffer.status != MTLCommandBufferStatusCompleted) {
      return -1;
    }
  }
  fresh = !sent_[slot];
  sent_[slot] = true;
  return slot;
}

xpc_object_t FrameRing::CreateXPCObject(int slot) const {
  if (slot < 0 || slot >= kSlots || !surfaces_[slot]) {
    return nullptr;
  }
  return IOSurfaceCreateXPCObject(surfaces_[slot]);
}

}  // namespace plume
