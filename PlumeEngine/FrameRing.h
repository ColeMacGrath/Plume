// Copies each frame Chromium draws into a small ring of IOSurfaces that Plume can keep showing.
//
// Chromium lends its IOSurface only for the length of OnAcceleratedPaint and reuses it afterwards,
// so the engine copies it into surfaces it owns. Plume receives each surface once over XPC
// and afterwards only the slot number of the newest frame.
//
// Chromium says which part changed since its previous frame. A slot is behind by every change since it was
// last written, so each copy covers those and no more. A blinking caret no longer copies the whole page.
// Small parts are copied in memory, because waking the GPU and waiting for it takes longer than the copy.

#ifndef PLUME_ENGINE_FRAME_RING_H_
#define PLUME_ENGINE_FRAME_RING_H_

#ifdef __cplusplus

#include <IOSurface/IOSurface.h>
#include <xpc/xpc.h>

#include <array>
#include <cstdint>
#include <optional>

namespace plume {

/// A part of a frame in pixels, from the top left corner.
struct FrameArea {
  int64_t left = 0;
  int64_t top = 0;
  int64_t right = 0;
  int64_t bottom = 0;

  bool empty() const { return right <= left || bottom <= top; }
};

/// What changed in a frame, as Chromium reports it.
struct FrameChange {
  /// The changed part since the frame with the previous number.
  FrameArea area;
  /// Chromium's running number for this frame.
  uint64_t number = 0;
};

class FrameRing {
 public:
  static constexpr int kSlots = 3;

  FrameRing();
  ~FrameRing();
  FrameRing(const FrameRing&) = delete;
  FrameRing& operator=(const FrameRing&) = delete;

  /// Brings the next slot up to date with `source`. Returns the slot, or -1 when the copy failed.
  /// Sets `fresh` when the slot's surface is new, so its XPC object must travel with the message.
  /// Without a `change`, or when its number doesn't follow the last one, the whole frame counts as changed.
  int Copy(IOSurfaceRef source, const std::optional<FrameChange>& change, bool& fresh);

  /// Forgets the last frame number, so the next frame is copied whole. Use when drawing stops or starts.
  void Restart() { last_.reset(); }

  /// A retained XPC wrapper for a slot's surface, or nullptr.
  xpc_object_t CreateXPCObject(int slot) const;

  /// Releases every surface, for example when the page is hidden for a long time or closes.
  void Reset();

 private:
  bool Prepare(size_t width, size_t height);

  std::array<IOSurfaceRef, kSlots> surfaces_{};
  /// Metal's view of each surface, retained. The surfaces stay for the life of the ring's size, so these can too.
  /// Chromium's own surface gets a new view for every frame, because Chromium may replace it at any time.
  std::array<const void*, kSlots> textures_{};
  std::array<bool, kSlots> sent_{};
  /// The part of each slot that is older than the newest frame.
  std::array<FrameArea, kSlots> behind_{};
  std::optional<uint64_t> last_;
  size_t width_ = 0;
  size_t height_ = 0;
  int next_ = 0;
};

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_ENGINE_FRAME_RING_H_
