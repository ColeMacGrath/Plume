// Copies each frame Chromium draws into a small ring of IOSurfaces that Plume can keep showing.
//
// Chromium lends its IOSurface only for the length of OnAcceleratedPaint and reuses it afterwards,
// so the engine copies it on the GPU into surfaces it owns. Plume receives each surface once over XPC
// and afterwards only the slot number of the newest frame.

#ifndef PLUME_ENGINE_FRAME_RING_H_
#define PLUME_ENGINE_FRAME_RING_H_

#ifdef __cplusplus

#include <IOSurface/IOSurface.h>
#include <xpc/xpc.h>

#include <array>

namespace plume {

class FrameRing {
 public:
  static constexpr int kSlots = 3;

  FrameRing();
  ~FrameRing();
  FrameRing(const FrameRing&) = delete;
  FrameRing& operator=(const FrameRing&) = delete;

  /// Copies `source` into the next slot. Returns the slot, or -1 when the copy failed.
  /// Sets `fresh` when the slot's surface is new, so its XPC object must travel with the message.
  int Copy(IOSurfaceRef source, bool& fresh);

  /// A retained XPC wrapper for a slot's surface, or nullptr.
  xpc_object_t CreateXPCObject(int slot) const;

  /// Releases every surface, for example when the page is hidden for a long time or closes.
  void Reset();

 private:
  bool Prepare(size_t width, size_t height);

  std::array<IOSurfaceRef, kSlots> surfaces_{};
  std::array<bool, kSlots> sent_{};
  size_t width_ = 0;
  size_t height_ = 0;
  int next_ = 0;
};

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_ENGINE_FRAME_RING_H_
