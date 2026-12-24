// Turns Chromium's accessibility updates into small JSON messages for Plume's PageReader.
//
// Chromium only collects them after an assistive app looked inside the page. The text belongs to the website, so it
// is never logged or kept here. Plume checks every value again.

#ifndef PLUME_ENGINE_PAGE_ACCESSIBILITY_H_
#define PLUME_ENGINE_PAGE_ACCESSIBILITY_H_

#ifdef __cplusplus

#include <functional>
#include <string>

#include "include/cef_values.h"

namespace plume {

/// Receives one JSON message of at most `kMaxOutlineBytes`.
using OutlineSink = std::function<void(const std::string&)>;

/// Sends the parts, focus and events of a tree update, split into bounded messages. The last one has `end` set.
void SendOutline(CefRefPtr<CefValue> value, const OutlineSink& sink);

/// Sends the parts that only moved.
void SendOutlineMoves(CefRefPtr<CefValue> value, const OutlineSink& sink);

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_ENGINE_PAGE_ACCESSIBILITY_H_
