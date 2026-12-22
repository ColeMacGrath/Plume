#include "FrameRing.h"

#import <IOSurface/IOSurfaceObjC.h>
#import <Metal/Metal.h>

#include <algorithm>
#include <cstring>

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

FrameArea Union(const FrameArea& a, const FrameArea& b) {
  if (a.empty()) return b;
  if (b.empty()) return a;
  return {std::min(a.left, b.left), std::min(a.top, b.top), std::max(a.right, b.right), std::max(a.bottom, b.bottom)};
}

FrameArea Clip(const FrameArea& a, const FrameArea& whole) {
  return {std::max(a.left, whole.left), std::max(a.top, whole.top), std::min(a.right, whole.right),
          std::min(a.bottom, whole.bottom)};
}

/// The largest change that is copied in memory.
constexpr int64_t kSmallPixels = 1024 * 1024;

bool CopyInMemory(IOSurfaceRef source, IOSurfaceRef target, const FrameArea& area) {
  // The locks wait for the GPU work already queued on either surface.
  if (IOSurfaceLock(source, kIOSurfaceLockReadOnly, nullptr) != kIOReturnSuccess) return false;
  const bool open = IOSurfaceLock(target, 0, nullptr) == kIOReturnSuccess;
  if (open) {
    const size_t from_row = IOSurfaceGetBytesPerRow(source);
    const size_t to_row = IOSurfaceGetBytesPerRow(target);
    const auto* from = static_cast<const uint8_t*>(IOSurfaceGetBaseAddress(source)) + area.left * 4;
    auto* to = static_cast<uint8_t*>(IOSurfaceGetBaseAddress(target)) + area.left * 4;
    const size_t bytes = static_cast<size_t>(area.right - area.left) * 4;
    for (int64_t row = area.top; row < area.bottom; row++) {
      std::memcpy(to + row * to_row, from + row * from_row, bytes);
    }
    IOSurfaceUnlock(target, 0, nullptr);
  }
  IOSurfaceUnlock(source, kIOSurfaceLockReadOnly, nullptr);
  return open;
}

bool CopyOnGPU(IOSurfaceRef source, id<MTLTexture> to, const FrameArea& area) {
  @autoreleasepool {
    id<MTLTexture> from = Texture(source);
    id<MTLCommandBuffer> buffer = [Queue() commandBuffer];
    id<MTLBlitCommandEncoder> blit = [buffer blitCommandEncoder];
    if (!from || !to || !buffer || !blit) {
      return false;
    }
    const MTLOrigin origin = MTLOriginMake(area.left, area.top, 0);
    [blit copyFromTexture:from
              sourceSlice:0
              sourceLevel:0
             sourceOrigin:origin
               sourceSize:MTLSizeMake(area.right - area.left, area.bottom - area.top, 1)
                toTexture:to
         destinationSlice:0
         destinationLevel:0
        destinationOrigin:origin];
    [blit endEncoding];
    [buffer commit];
    // Chromium reclaims its surface when OnAcceleratedPaint returns, so the copy must finish first.
    [buffer waitUntilCompleted];
    if (buffer.status != MTLCommandBufferStatusCompleted) {
      return false;
    }
  }
  return true;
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
  for (const void*& texture : textures_) {
    if (texture) CFRelease(texture);
    texture = nullptr;
  }
  sent_.fill(false);
  last_.reset();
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
  for (int slot = 0; slot < kSlots; ++slot) {
    textures_[slot] = CFBridgingRetain(Texture(surfaces_[slot]));
    if (!textures_[slot]) {
      Reset();
      return false;
    }
  }
  // Nothing has been written yet, so every slot is behind by the whole frame.
  behind_.fill({0, 0, static_cast<int64_t>(width), static_cast<int64_t>(height)});
  width_ = width;
  height_ = height;
  return true;
}

int FrameRing::Copy(IOSurfaceRef source, const std::optional<FrameChange>& change, bool& fresh) {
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

  const FrameArea whole{0, 0, static_cast<int64_t>(width), static_cast<int64_t>(height)};
  FrameArea changed = whole;
  if (change && last_ && change->number == *last_ + 1) {
    changed = Clip(change->area, whole);
    if (changed.empty()) changed = whole;
  }
  if (change) last_ = change->number;
  else last_.reset();
  for (FrameArea& area : behind_) area = Union(area, changed);
  const FrameArea area = behind_[slot];

  const bool small = (area.right - area.left) * (area.bottom - area.top) <= kSmallPixels;
  id<MTLTexture> target = (__bridge id<MTLTexture>)textures_[slot];
  if (!(small ? CopyInMemory(source, surfaces_[slot], area) : CopyOnGPU(source, target, area))) {
    return -1;
  }
  behind_[slot] = {};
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
