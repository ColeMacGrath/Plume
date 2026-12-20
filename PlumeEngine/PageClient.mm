#include "PageClient.h"

#include <dispatch/dispatch.h>

#include <algorithm>
#include <cmath>

#include "Engine.h"
#include "Messages.h"
#include "include/cef_parser.h"
#if defined(PLUME_FIXTURES)
#include "include/wrapper/cef_stream_resource_handler.h"
#endif
#include "include/cef_request_context.h"
#include "include/cef_ssl_status.h"

namespace plume {

namespace {

// Certificate problems Chromium treats as errors, without the two it treats as minor.
constexpr uint32_t kCertificateErrors = 0xFFFF & ~(CERT_STATUS_NO_REVOCATION_MECHANISM |
                                                  CERT_STATUS_UNABLE_TO_CHECK_REVOCATION);

constexpr int kErrorAborted = -3;

bool SecureEntry(CefRefPtr<CefNavigationEntry> entry) {
  bool secure = false;
  if (CefRefPtr<CefSSLStatus> status = entry->GetSSLStatus()) {
    const uint32_t mixed = SSL_CONTENT_DISPLAYED_INSECURE_CONTENT | SSL_CONTENT_RAN_INSECURE_CONTENT;
    secure = status->IsSecureConnection() && (status->GetCertStatus() & kCertificateErrors) == 0 &&
             (status->GetContentStatus() & mixed) == 0;
  }
  return secure;
}

std::string Bounded(const CefString& value, size_t limit) {
  std::string text = value.ToString();
  if (text.size() <= limit) {
    return text;
  }
  // Cut on a character boundary so Plume always receives valid UTF-8.
  size_t end = limit;
  while (end > 0 && (static_cast<unsigned char>(text[end]) & 0xC0) == 0x80) {
    --end;
  }
  return text.substr(0, end);
}

struct Address {
  std::string scheme;
  std::string origin;  // scheme://host:port, lowercase as Chromium normalizes it.
};

std::optional<Address> Parse(const CefString& url) {
  CefURLParts parts;
  if (!CefParseURL(url, parts)) {
    return std::nullopt;
  }
  Address address;
  address.scheme = CefString(&parts.scheme).ToString();
  std::string host = CefString(&parts.host).ToString();
  std::string port = CefString(&parts.port).ToString();
  if (port.empty()) {
    port = address.scheme == "http" ? "80" : address.scheme == "https" ? "443" : "";
  }
  address.origin = address.scheme + "://" + host + ":" + port;
  return address;
}

bool ReadInt(xpc_object_t message, const char* key, int low, int high, int& value) {
  xpc_object_t object = xpc_dictionary_get_value(message, key);
  if (!object || xpc_get_type(object) != XPC_TYPE_INT64) {
    return false;
  }
  int64_t number = xpc_int64_get_value(object);
  if (number < low || number > high) {
    return false;
  }
  value = static_cast<int>(number);
  return true;
}

bool ReadDouble(xpc_object_t message, const char* key, double low, double high, double& value) {
  xpc_object_t object = xpc_dictionary_get_value(message, key);
  if (!object || xpc_get_type(object) != XPC_TYPE_DOUBLE) {
    return false;
  }
  double number = xpc_double_get_value(object);
  if (!std::isfinite(number) || number < low || number > high) {
    return false;
  }
  value = number;
  return true;
}

uint32_t ReadModifiers(xpc_object_t message) {
  // Only the flags Plume may set: keyboard modifiers, mouse buttons, keypad and repeat.
  constexpr uint32_t allowed = EVENTFLAG_CAPS_LOCK_ON | EVENTFLAG_SHIFT_DOWN | EVENTFLAG_CONTROL_DOWN |
                               EVENTFLAG_ALT_DOWN | EVENTFLAG_LEFT_MOUSE_BUTTON |
                               EVENTFLAG_MIDDLE_MOUSE_BUTTON | EVENTFLAG_RIGHT_MOUSE_BUTTON |
                               EVENTFLAG_COMMAND_DOWN | EVENTFLAG_IS_KEY_PAD | EVENTFLAG_IS_REPEAT |
                               EVENTFLAG_PRECISION_SCROLLING_DELTA;
  return static_cast<uint32_t>(xpc_dictionary_get_uint64(message, "modifiers")) & allowed;
}

const char* DialogKind(CefJSDialogHandler::JSDialogType type) {
  switch (type) {
    case JSDIALOGTYPE_ALERT:
      return "alert";
    case JSDIALOGTYPE_CONFIRM:
      return "confirm";
    case JSDIALOGTYPE_PROMPT:
      return "prompt";
    case JSDIALOGTYPE_NUM_VALUES:
      break;
  }
  return "alert";
}

}  // namespace

PageClient::PageClient(std::string identifier,
                       int width,
                       int height,
                       double scale,
                       bool visible,
                       std::shared_ptr<ProxyGuard> proxy_guard)
    : identifier_(std::move(identifier)),
      width_(width),
      height_(height),
      scale_(scale),
      visible_(visible),
      proxy_guard_(std::move(proxy_guard)) {}

bool PageClient::Start(const std::string& url, CefRefPtr<CefRequestContext> context) {
  CefWindowInfo window;
  window.SetAsWindowless(nullptr);
  window.shared_texture_enabled = true;
  window.runtime_style = CEF_RUNTIME_STYLE_ALLOY;

  CefBrowserSettings settings;
  if (!enable_scripts) {
    settings.javascript = STATE_DISABLED;
  }
  settings.windowless_frame_rate = 60;
  settings.background_color = 0xFFFFFFFF;

  // Plume chooses the first address with the same rules as every later visit.
  std::string first = "about:blank";
  if (auto address = Parse(url); address && address->scheme == "https") {
    first = url;
  }
  started_ = CefBrowserHost::CreateBrowser(window, this, first, settings, nullptr, context);
  return started_;
}

void PageClient::Close() {
  if (closing_) {
    return;
  }
  closing_ = true;
  CancelQuestions();
  download_retries_.clear();
  pending_retry_.reset();
  auto downloads = std::move(downloads_);
  for (auto& [id, download] : downloads) {
    if (download.control) download.control->Cancel();
  }
  if (dialog_) {
    dialog_->Continue(false, CefString());
    dialog_ = nullptr;
  }
  if (browser_) {
    browser_->GetHost()->CloseBrowser(true);
  } else if (!started_) {
    pending_.clear();
    Engine::Shared().PageClosed(identifier_);
  }
}

xpc_object_t PageClient::Message(const char* operation) const {
  xpc_object_t message = xpc_dictionary_create_empty();
  xpc_dictionary_set_string(message, message::kOperation, operation);
  xpc_dictionary_set_string(message, message::kPage, identifier_.c_str());
  return message;
}

// MARK: Plume's requests

void PageClient::Receive(const std::string& operation, xpc_object_t message) {
  if (closing_) {
    return;
  }
  if (!browser_) {
    if (pending_.size() < 64) {
      pending_.emplace_back(operation, message);
    }
    return;
  }
  CefRefPtr<CefBrowserHost> host = browser_->GetHost();
  if (operation == "answer") {
    Answer(message);
  } else if (operation == "destination" || operation == "cancelDownload" ||
             operation == "pauseDownload" || operation == "resumeDownload" ||
             operation == "downloadAgain" || operation == "abandonDownloadAgain" ||
             operation == "stopDownload" || operation == "forgetDownloadAgain") {
    DownloadRequest(operation, message);
  } else if (operation == message::kNavigate) {
    Navigate(message);
  } else if (operation == message::kBack) {
    browser_->GoBack();
  } else if (operation == message::kForward) {
    browser_->GoForward();
  } else if (operation == message::kReload) {
    browser_->Reload();
  } else if (operation == message::kStop) {
    browser_->StopLoad();
  } else if (operation == message::kResize) {
    Resize(message);
  } else if (operation == message::kVisible) {
    visible_ = xpc_dictionary_get_bool(message, "value");
    host->WasHidden(!visible_);
    if (!visible_) {
      CancelQuestions();
      host->SendCaptureLostEvent();
    }
  } else if (operation == message::kFocus) {
    host->SetFocus(xpc_dictionary_get_bool(message, "value"));
  } else if (operation == message::kMouse) {
    Mouse(message);
  } else if (operation == message::kKey) {
    Key(message);
  } else if (operation == message::kIme) {
    Ime(message);
  } else if (operation == message::kEdit) {
    Edit(message);
  } else if (operation == message::kZoom) {
    double level = 0;
    if (ReadDouble(message, "level", -8, 9, level)) {
      host->SetZoomLevel(level);
    }
  } else if (operation == message::kFind) {
    auto text = ReadString(message, "text", message::kMaxTextBytes);
    if (!text || text->empty()) {
      host->StopFinding(true);
    } else {
      host->Find(*text, xpc_dictionary_get_bool(message, "forward"), false,
                 xpc_dictionary_get_bool(message, "next"));
    }
  } else if (operation == message::kDialogReply) {
    if (dialog_) {
      auto text = ReadString(message, "text", message::kMaxTextBytes);
      dialog_->Continue(xpc_dictionary_get_bool(message, "accept"), text.value_or(std::string()));
      dialog_ = nullptr;
    }
  } else if (operation == message::kScripts) {
    auto list = xpc_dictionary_get_array(message, "sites");
    proxy_guard_->block_scripts = true;
    if (!list || xpc_array_get_count(list) > 10000 || xpc_dictionary_get_bool(message, "overflow")) return;
    std::set<std::string> sites;
    for (size_t i = 0; i < xpc_array_get_count(list); ++i) {
      const char* site = xpc_array_get_string(list, i);
      if (!site || strnlen(site, 1025) > 1024) return;
      auto address = Parse(site);
      if (!address || address->scheme != "https") return;
      sites.insert(address->origin);
    }
    auto context = host->GetRequestContext();
    auto& previous = proxy_guard_->script_blocks;
    for (const auto& site : previous) {
      if (!sites.contains(site)) context->SetContentSetting(site, {}, CEF_CONTENT_SETTING_TYPE_JAVASCRIPT,
                                                           CEF_CONTENT_SETTING_VALUE_DEFAULT);
    }
    for (const auto& site : sites) {
      if (!previous.contains(site)) context->SetContentSetting(site, {}, CEF_CONTENT_SETTING_TYPE_JAVASCRIPT,
                                                             CEF_CONTENT_SETTING_VALUE_BLOCK);
    }
    previous = std::move(sites);
    proxy_guard_->block_scripts = false;
  }
}

void PageClient::Navigate(xpc_object_t message) {
  auto url = ReadString(message, "url", message::kMaxAddressBytes);
  auto address = url ? Parse(*url) : std::nullopt;
  if (!address) {
    return;
  }
  if (address->scheme == "https") {
    http_origin_.clear();
  } else if (address->scheme == "http" && xpc_dictionary_get_bool(message, "http")) {
    // Plume asked the person first. Only this exact origin may load over HTTP during this visit.
    http_origin_ = address->origin;
  } else if (address->scheme != "chrome-extension") {
    return;
  }
  browser_->GetMainFrame()->LoadURL(*url);
}

void PageClient::Resize(xpc_object_t message) {
  int width = 0;
  int height = 0;
  double scale = 0;
  if (!ReadInt(message, "width", 1, message::kMaxViewPoints, width) ||
      !ReadInt(message, "height", 1, message::kMaxViewPoints, height) ||
      !ReadDouble(message, "scale", 1, message::kMaxScale, scale)) {
    return;
  }
  const bool rescaled = scale != scale_;
  width_ = width;
  height_ = height;
  scale_ = scale;
  if (rescaled) {
    browser_->GetHost()->NotifyScreenInfoChanged();
  }
  browser_->GetHost()->WasResized();
}

void PageClient::Mouse(xpc_object_t message) {
  auto kind = ReadString(message, "kind", 16);
  double x = 0;
  double y = 0;
  if (!kind || !ReadDouble(message, "x", -message::kMaxViewPoints, message::kMaxViewPoints, x) ||
      !ReadDouble(message, "y", -message::kMaxViewPoints, message::kMaxViewPoints, y)) {
    return;
  }
  CefMouseEvent event;
  event.x = static_cast<int>(std::lround(x));
  event.y = static_cast<int>(std::lround(y));
  event.modifiers = ReadModifiers(message);
  CefRefPtr<CefBrowserHost> host = browser_->GetHost();

  if (*kind == "move" || *kind == "leave") {
    host->SendMouseMoveEvent(event, *kind == "leave");
  } else if (*kind == "down" || *kind == "up") {
    int button = 0;
    int clicks = 1;
    if (!ReadInt(message, "button", MBT_LEFT, MBT_RIGHT, button)) {
      return;
    }
    ReadInt(message, "clicks", 1, 3, clicks);
    host->SendMouseClickEvent(event, static_cast<cef_mouse_button_type_t>(button), *kind == "up", clicks);
  } else if (*kind == "wheel") {
    double dx = 0;
    double dy = 0;
    ReadDouble(message, "dx", -100000, 100000, dx);
    ReadDouble(message, "dy", -100000, 100000, dy);
    host->SendMouseWheelEvent(event, static_cast<int>(std::lround(dx)), static_cast<int>(std::lround(dy)));
  }
}

void PageClient::Key(xpc_object_t message) {
  auto kind = ReadString(message, "kind", 16);
  int code = 0;
  if (!kind || !ReadInt(message, "code", 0, 0xFFFF, code)) {
    return;
  }
  CefKeyEvent event;
  if (*kind == "rawdown") {
    event.type = KEYEVENT_RAWKEYDOWN;
  } else if (*kind == "down") {
    event.type = KEYEVENT_KEYDOWN;
  } else if (*kind == "up") {
    event.type = KEYEVENT_KEYUP;
  } else if (*kind == "char") {
    event.type = KEYEVENT_CHAR;
  } else {
    return;
  }
  event.native_key_code = code;
  event.modifiers = ReadModifiers(message);
  event.character = static_cast<char16_t>(xpc_dictionary_get_uint64(message, "character") & 0xFFFF);
  event.unmodified_character = static_cast<char16_t>(xpc_dictionary_get_uint64(message, "unmodified") & 0xFFFF);
  browser_->GetHost()->SendKeyEvent(event);
}

void PageClient::Ime(xpc_object_t message) {
  auto kind = ReadString(message, "kind", 16);
  if (!kind) {
    return;
  }
  CefRefPtr<CefBrowserHost> host = browser_->GetHost();
  auto text = ReadString(message, "text", message::kMaxTextBytes).value_or(std::string());
  CefRange replacement = CefRange::InvalidRange();
  int from = 0;
  int to = 0;
  if (ReadInt(message, "from", 0, INT32_MAX, from) && ReadInt(message, "to", from, INT32_MAX, to)) {
    replacement = CefRange(static_cast<uint32_t>(from), static_cast<uint32_t>(to));
  }
  if (*kind == "set") {
    CefString composed(text);
    const uint32_t length = static_cast<uint32_t>(composed.length());
    int selection_from = static_cast<int>(length);
    int selection_to = static_cast<int>(length);
    ReadInt(message, "selectionFrom", 0, static_cast<int>(length), selection_from);
    ReadInt(message, "selectionTo", selection_from, static_cast<int>(length), selection_to);
    CefCompositionUnderline underline;
    underline.range = CefRange(0, length);
    underline.color = 0xFF000000;
    underline.background_color = 0;
    underline.thick = 0;
    underline.style = CEF_CUS_SOLID;
    host->ImeSetComposition(composed, {underline}, replacement,
                            CefRange(static_cast<uint32_t>(selection_from), static_cast<uint32_t>(selection_to)));
  } else if (*kind == "commit") {
    host->ImeCommitText(text, replacement, 0);
  } else if (*kind == "finish") {
    host->ImeFinishComposingText(false);
  } else if (*kind == "cancel") {
    host->ImeCancelComposition();
  }
}

void PageClient::Edit(xpc_object_t message) {
  auto command = ReadString(message, "command", 32);
  CefRefPtr<CefFrame> frame = browser_->GetFocusedFrame();
  if (!command || !frame) {
    return;
  }
  if (*command == "copy") {
    frame->Copy();
  } else if (*command == "cut") {
    frame->Cut();
  } else if (*command == "paste") {
    frame->Paste();
  } else if (*command == "pasteAndMatchStyle") {
    frame->PasteAndMatchStyle();
  } else if (*command == "selectAll") {
    frame->SelectAll();
  } else if (*command == "undo") {
    frame->Undo();
  } else if (*command == "redo") {
    frame->Redo();
  } else if (*command == "delete") {
    frame->Delete();
  }
}

// MARK: Drawing

void PageClient::GetViewRect(CefRefPtr<CefBrowser> browser, CefRect& rect) {
  rect = CefRect(0, 0, width_, height_);
}

bool PageClient::GetScreenInfo(CefRefPtr<CefBrowser> browser, CefScreenInfo& info) {
  info.device_scale_factor = static_cast<float>(scale_);
  info.depth = 24;
  info.depth_per_component = 8;
  info.rect = CefRect(0, 0, width_, height_);
  info.available_rect = info.rect;
  return true;
}

void PageClient::OnPopupShow(CefRefPtr<CefBrowser> browser, bool show) {
  if (!show) {
    popup_.Reset();
    popup_rect_ = CefRect();
    xpc_object_t message = Message(message::kPopup);
    xpc_dictionary_set_bool(message, "show", false);
    Engine::Shared().Send(message);
  }
}

void PageClient::OnPopupSize(CefRefPtr<CefBrowser> browser, const CefRect& rect) {
  popup_rect_ = rect;
}

void PageClient::OnAcceleratedPaint(CefRefPtr<CefBrowser> browser,
                                    PaintElementType type,
                                    const RectList& dirty,
                                    const CefAcceleratedPaintInfo& info) {
  if (closing_) {
    return;
  }
  auto surface = static_cast<IOSurfaceRef>(info.shared_texture_io_surface);
  FrameRing& ring = type == PET_POPUP ? popup_ : view_;
  bool fresh = false;
  const int slot = ring.Copy(surface, fresh);
  if (slot < 0) {
    return;
  }
  xpc_object_t message = Message(type == PET_POPUP ? message::kPopup : message::kFrame);
  xpc_dictionary_set_int64(message, "slot", slot);
  xpc_dictionary_set_int64(message, "width", static_cast<int64_t>(IOSurfaceGetWidth(surface)));
  xpc_dictionary_set_int64(message, "height", static_cast<int64_t>(IOSurfaceGetHeight(surface)));
  xpc_dictionary_set_double(message, "scale", scale_);
  if (fresh) {
    xpc_object_t object = ring.CreateXPCObject(slot);
    if (object) {
      xpc_dictionary_set_value(message, "surface", object);
    }
  }
  if (type == PET_POPUP) {
    xpc_dictionary_set_bool(message, "show", true);
    xpc_dictionary_set_int64(message, "x", popup_rect_.x);
    xpc_dictionary_set_int64(message, "y", popup_rect_.y);
    xpc_dictionary_set_int64(message, "pointWidth", popup_rect_.width);
    xpc_dictionary_set_int64(message, "pointHeight", popup_rect_.height);
  }
  Engine::Shared().Send(message);
}

void PageClient::OnImeCompositionRangeChanged(CefRefPtr<CefBrowser> browser,
                                              const CefRange& range,
                                              const RectList& bounds) {
  if (bounds.empty()) {
    return;
  }
  const CefRect& first = bounds.front();
  xpc_object_t message = Message(message::kComposition);
  xpc_dictionary_set_int64(message, "x", first.x);
  xpc_dictionary_set_int64(message, "y", first.y);
  xpc_dictionary_set_int64(message, "width", first.width);
  xpc_dictionary_set_int64(message, "height", first.height);
  Engine::Shared().Send(message);
}

// MARK: Page state

void PageClient::OnLoadingStateChange(CefRefPtr<CefBrowser> browser, bool loading, bool back, bool forward) {
  xpc_object_t message = Message(message::kState);
  xpc_dictionary_set_bool(message, "loading", loading);
  xpc_dictionary_set_bool(message, "back", back);
  xpc_dictionary_set_bool(message, "forward", forward);
  Engine::Shared().Send(message);
  if (!loading) {
    SendSecurity();
  }
}

void PageClient::OnLoadStart(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, TransitionType) {
  // Unlike address changes, this excludes history state and fragment changes in a live call.
  if (!frame->IsMain() || !media_granted_) return;
  media_granted_ = false;
  Engine::Shared().Send(Message("callDocumentEnded"));
}

void PageClient::OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int status) {
  if (frame->IsMain()) {
    SendSecurity();
  }
}

void PageClient::SendSecurity() {
  if (!browser_) {
    return;
  }
  CefRefPtr<CefNavigationEntry> entry = browser_->GetHost()->GetVisibleNavigationEntry();
  if (!entry || !entry->IsValid()) {
    return;
  }
  const CefString url = entry->GetURL();
  xpc_object_t message = Message(message::kSecurity);
  xpc_dictionary_set_string(message, "url", Bounded(url, message::kMaxAddressBytes).c_str());
  xpc_dictionary_set_bool(message, "secure", SecureEntry(entry));
  Engine::Shared().Send(message);
}

void PageClient::OnLoadError(CefRefPtr<CefBrowser> browser,
                             CefRefPtr<CefFrame> frame,
                             ErrorCode code,
                             const CefString& text,
                             const CefString& url) {
  if (!frame->IsMain() || (code == kErrorAborted && url == "about:blank")) {
    return;
  }
  xpc_object_t message = Message(message::kFailure);
  xpc_dictionary_set_int64(message, "code", code);
  xpc_dictionary_set_string(message, "url", Bounded(url, message::kMaxAddressBytes).c_str());
  Engine::Shared().Send(message);
}

void PageClient::OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& url) {
  if (!frame->IsMain()) {
    return;
  }
  xpc_object_t message = Message(message::kState);
  // CEF reports this main-frame commit before slow subresources finish. Bind the
  // TLS evidence to this exact address and check again at load end for mixed content.
  auto entry = browser->GetHost()->GetVisibleNavigationEntry();
  const bool secure = entry && entry->IsValid() && entry->GetURL() == url && SecureEntry(entry);
  xpc_dictionary_set_bool(message, "secure", secure);
  if (secure && media_granted_) xpc_dictionary_set_bool(message, "secureCall", true);
  xpc_dictionary_set_string(message, "url", Bounded(url, message::kMaxAddressBytes).c_str());
  Engine::Shared().Send(message);
}

void PageClient::OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString& title) {
  xpc_object_t message = Message(message::kState);
  xpc_dictionary_set_string(message, "title", Bounded(title, message::kMaxTitleBytes).c_str());
  Engine::Shared().Send(message);
}

void PageClient::OnLoadingProgressChange(CefRefPtr<CefBrowser> browser, double progress) {
  xpc_object_t message = Message(message::kState);
  xpc_dictionary_set_double(message, "progress", std::clamp(progress, 0.0, 1.0));
  Engine::Shared().Send(message);
}

bool PageClient::OnCursorChange(CefRefPtr<CefBrowser> browser,
                                CefCursorHandle cursor,
                                cef_cursor_type_t type,
                                const CefCursorInfo& custom) {
  xpc_object_t message = Message(message::kCursor);
  // Custom cursor images are drawn by the page, so Plume shows the arrow instead.
  xpc_dictionary_set_int64(message, "type", type == CT_CUSTOM ? CT_POINTER : type);
  Engine::Shared().Send(message);
  return true;
}

void PageClient::OnFullscreenModeChange(CefRefPtr<CefBrowser> browser, bool fullscreen) {
  // Plume keeps its own window chrome. A page asking for full screen stays inside the tab.
  if (fullscreen) {
    browser->GetHost()->ExitFullscreen(true);
  }
}

// MARK: Lifetime

void PageClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  browser_ = browser;
  if (!visible_) {
    browser->GetHost()->WasHidden(true);
  }
  if (closing_) {
    pending_.clear();
    browser->GetHost()->CloseBrowser(true);
    return;
  }
  auto pending = std::move(pending_);
  pending_.clear();
  for (auto& [operation, message] : pending) {
    Receive(operation, message);
  }
}

void PageClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  CancelQuestions();
  browser_ = nullptr;
  view_.Reset();
  popup_.Reset();
  dialog_ = nullptr;
  pending_.clear();
  Engine::Shared().PageClosed(identifier_);
}

void PageClient::OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                           TerminationStatus status,
                                           int error_code,
                                           const CefString& error_string) {
  Engine::Shared().Send(Message(message::kCrashed));
}

// MARK: Plume's rules

bool PageClient::OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                CefRefPtr<CefRequest> request,
                                bool user_gesture,
                                bool is_redirect) {
  if (frame->IsMain()) {
    CancelQuestions();
    download_url_.clear();
  }
  const CefString url = request->GetURL();
  if (url.ToString().size() > message::kMaxAddressBytes) return true;
  if (proxy_guard_ && ShouldCancelForProxy(url, *proxy_guard_)) {
    if (frame->IsMain()) {
      Blocked(Bounded(url, message::kMaxAddressBytes), "proxy");
    }
    return true;
  }
  auto address = Parse(url);
  if (!address) {
    Blocked(url.ToString(), "malformed");
    return true;
  }
  const std::string& scheme = address->scheme;
  if (enable_scripts && scheme == "https") {
    auto context = browser->GetHost()->GetRequestContext();
    const auto type = CEF_CONTENT_SETTING_TYPE_JAVASCRIPT;
    bool blocked = proxy_guard_->block_scripts || proxy_guard_->script_blocks.contains(address->origin);
    if (!frame->IsMain()) {
      auto top = Parse(browser->GetMainFrame()->GetURL());
      if (blocked || !top || proxy_guard_->script_blocks.contains(top->origin)) return true;
    }
    // Reconcile settings retained on disk from a previous engine session.
    if (blocked != (context->GetContentSetting(url, {}, type) == CEF_CONTENT_SETTING_VALUE_BLOCK)) {
      context->SetContentSetting(url, {}, type, blocked ? CEF_CONTENT_SETTING_VALUE_BLOCK
                                                       : CEF_CONTENT_SETTING_VALUE_DEFAULT);
    }
    if (blocked && context->GetContentSetting(url, {}, type) != CEF_CONTENT_SETTING_VALUE_BLOCK) return true;
  }
  if (frame->IsMain() && scheme != "https" && scheme != "http" && url != "about:blank") {
    return true;
  }
  if (scheme == "https" || scheme == "about" || scheme == "blob") {
    return false;
  }
  if (scheme == "http" && address->origin == http_origin_) {
    return false;
  }
  if (!frame->IsMain() && scheme == "data") {
    // The renderer enforces the parent document’s script policy.
    return false;
  }
  if (scheme == "chrome-extension") {
    return false;  // Extension pages are limited by Chromium's own extension rules.
  }
  if (frame->IsMain()) {
    Blocked(Bounded(url, message::kMaxAddressBytes), scheme == "http" ? "insecure" : "scheme");
  }
  return true;
}

void PageClient::Blocked(const std::string& url, const char* reason) {
  xpc_object_t message = Message(message::kBlocked);
  xpc_dictionary_set_string(message, "url", url.c_str());
  xpc_dictionary_set_string(message, "reason", reason);
  Engine::Shared().Send(message);
}

bool PageClient::OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                                  CefRefPtr<CefFrame> frame,
                                  const CefString& target_url,
                                  WindowOpenDisposition disposition,
                                  bool user_gesture) {
  auto address = Parse(target_url);
  if (user_gesture && address && (address->scheme == "https" || address->scheme == "http")) {
    xpc_object_t message = Message(message::kOpenTab);
    xpc_dictionary_set_string(message, "url", Bounded(target_url, message::kMaxAddressBytes).c_str());
    xpc_dictionary_set_bool(message, "background", disposition == CEF_WOD_NEW_BACKGROUND_TAB);
    Engine::Shared().Send(message);
  }
  return true;  // Plume opens new tabs itself, in the same space and engine.
}

bool PageClient::OnBeforePopup(CefRefPtr<CefBrowser> browser,
                               CefRefPtr<CefFrame> frame,
                               int popup_id,
                               const CefString& target_url,
                               const CefString& target_frame_name,
                               WindowOpenDisposition disposition,
                               bool user_gesture,
                               const CefPopupFeatures& features,
                               CefWindowInfo& window_info,
                               CefRefPtr<CefClient>& client,
                               CefBrowserSettings& settings,
                               CefRefPtr<CefDictionaryValue>& extra_info,
                               bool* no_javascript_access) {
  // Pages never open windows. A popup the person clicked for becomes a normal Plume tab without an opener.
  OnOpenURLFromTab(browser, frame, target_url, disposition, user_gesture);
  return true;
}

bool PageClient::GetAuthCredentials(CefRefPtr<CefBrowser> browser,
                                    const CefString& origin_url,
                                    bool is_proxy,
                                    const CefString& host,
                                    int port,
                                    const CefString& realm,
                                    const CefString& scheme,
                                    CefRefPtr<CefAuthCallback> callback) {
  // Never supply proxy credentials to origin servers, and always cancel explicitly
  // so Chromium's windowless runtime never creates a Views modal login dialog.
  if (!is_proxy || !proxy_guard_ || port < 1 || port > 65535) {
    callback->Cancel();
    return true;
  }
  std::string normalized = host.ToString();
  for (char& ch : normalized) {
    if (ch >= 'A' && ch <= 'Z') {
      ch = static_cast<char>(ch - 'A' + 'a');
    }
  }
  const std::string key = normalized + ":" + std::to_string(port);
  const std::string attempt = key + "|" + origin_url.ToString();
  if (last_proxy_auth_key_ == attempt) {
    // Already tried once for this target and proxy rejected it; fail closed cleanly.
    callback->Cancel();
    return true;
  }
  std::pair<std::string, std::string> credential;
  {
    std::lock_guard<std::mutex> lock(proxy_guard_->auth_mutex);
    auto found = proxy_guard_->credentials.find(key);
    if (found == proxy_guard_->credentials.end()) {
      callback->Cancel();
      return true;
    }
    credential = found->second;
  }
  last_proxy_auth_key_ = attempt;
  callback->Continue(credential.first, credential.second);
  return true;
}

#if defined(PLUME_FIXTURES)
// The UI runner cannot bind sockets. Serve only this reserved Debug loopback origin inside CEF.
CefRefPtr<CefResourceHandler> PageClient::GetResourceHandler(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>,
                                                            CefRefPtr<CefRequest> request) {
  auto url = request->GetURL().ToString();
  if (url == "https://plume-call.invalid/offer") {
    // No devices, ICE gathering or remote peers. Negotiate both media kinds inside a single renderer.
    static char offer[] = R"HTML(<title>Starting</title><script>
      document.onclick = async () => {
        try {
          const stream = await navigator.mediaDevices.getDisplayMedia({video:true, audio:true});
          stream.getTracks().forEach(track => track.stop());
          document.title = 'Unexpected access';
        } catch (error) { document.title = error.name; }
      };
      (async () => {
        const a = new RTCPeerConnection({iceServers:[]}), b = new RTCPeerConnection({iceServers:[]});
        try {
          a.addTransceiver('audio');
          a.addTransceiver('video');
          await b.setRemoteDescription(await a.createOffer());
          const {sdp} = await b.createAnswer();
          document.title = sdp.includes('m=audio ') && sdp.includes('m=video ') &&
            typeof navigator.mediaDevices.getDisplayMedia === 'function' ? 'Media ready' : 'Missing media';
        } finally { a.close(); b.close(); }
      })().catch(() => document.title = 'Negotiation failed');
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(offer, sizeof(offer) - 1));
  }
  if (!url.starts_with("http://127.0.0.1:18081/")) return nullptr;
  static char form[] = R"HTML(<title>Tidal pools</title><script>document.title="Scripts ran"</script>
    <style>body{display:grid;place-items:center;background:#f2f8fc;color:#123}input{width:50vw;height:25vh}</style>
    <form action="/sent"><input name="q" aria-label="Search"></form>)HTML";
  static char result[] = R"HTML(<title>Form received</title>
    <style>body{margin:0;background:white;color:#143746}h1{border-left:32px solid #007060;padding:30px}</style>
    <h1>Form received</h1>)HTML";
  auto stream = url == "http://127.0.0.1:18081/sent?q=tide"
      ? CefStreamReader::CreateForData(result, sizeof(result) - 1)
      : CefStreamReader::CreateForData(form, sizeof(form) - 1);
  return new CefStreamResourceHandler("text/html", stream);
}
#endif

CefResourceRequestHandler::ReturnValue PageClient::OnBeforeResourceLoad(CefRefPtr<CefBrowser> browser,
                                                                        CefRefPtr<CefFrame> frame,
                                                                        CefRefPtr<CefRequest> request,
                                                                        CefRefPtr<CefCallback> callback) {
  const CefString url = request->GetURL();
  if (proxy_guard_ && ShouldCancelForProxy(url, *proxy_guard_)) {
    if (request->GetResourceType() == RT_MAIN_FRAME || (frame && frame->IsMain())) {
      std::string blocked_url = Bounded(url, message::kMaxAddressBytes);
      CefRefPtr<PageClient> self(this);
      dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->closing_) {
          self->Blocked(blocked_url, "proxy");
        }
      });
    }
    return RV_CANCEL;
  }
  if (frame && frame->IsMain() && request->GetResourceType() == RT_MAIN_FRAME) {
    last_proxy_auth_key_.clear();
  }
  if (IsStarterTracker(request)) return RV_CANCEL;
  // Global Privacy Control, as Plume's WebKit pages send it.
  request->SetHeaderByName("Sec-GPC", "1", true);
  return RV_CONTINUE;
}

void PageClient::RejectRetry(uint32_t id) {
  auto event = Message("retryRejected");
  xpc_dictionary_set_int64(event, "id", id);
  Engine::Shared().Send(event);
}

bool PageClient::GrantRetry(uint32_t id, std::string source) {
  return download_retries_.size() < 128 &&
         download_retries_.emplace(id, std::move(source)).second;
}

void PageClient::DownloadRequest(const std::string& operation, xpc_object_t message) {
  auto value = xpc_dictionary_get_value(message, "id");
  if (!value || xpc_get_type(value) != XPC_TYPE_INT64) return;
  int64_t raw_id = xpc_int64_get_value(value);
  if (raw_id < 1 || raw_id > UINT32_MAX) return;
  uint32_t id = static_cast<uint32_t>(raw_id);
  if (operation == "forgetDownloadAgain") {
    download_retries_.erase(id);
    return;
  }
  if (operation == "abandonDownloadAgain") {
    // Keep the tombstone until CEF's asynchronous start callback arrives. It cannot
    // be used to authorize another request, even if a late callback has the same URL.
    if (pending_retry_ && pending_retry_->id == id) pending_retry_->abandoned = true;
    return;
  }
  if (operation == "downloadAgain") {
    auto grant = download_retries_.extract(id);
    if (grant.empty() || pending_retry_ || !download_url_.empty() || downloads_.size() >= 16 ||
        !proxy_guard_ || ShouldCancelForProxy(grant.mapped(), *proxy_guard_)) {
      RejectRetry(id);
      return;
    }
    pending_retry_ = PendingRetry{id, std::move(grant.mapped())};
    // StartDownload performs a fresh GET and bypasses CanDownload by design.
    browser_->GetHost()->StartDownload(pending_retry_->source);
    return;
  }
  auto it = downloads_.find(id);
  if (operation == "pauseDownload" || operation == "resumeDownload") {
    if (it == downloads_.end() || it->second.cancelled || it->second.path.empty() ||
        !it->second.control) {
      auto event = Message("controlRejected");
      xpc_dictionary_set_int64(event, "id", id);
      Engine::Shared().Send(event);
      return;
    }
    auto control = it->second.control;
    if (operation == "pauseDownload") control->Pause();
    else control->Resume();
    return;
  }
  if (it == downloads_.end()) return;
  auto& download = it->second;
  auto path = ReadString(message, "path", 4096);
  if (operation == "destination" && download.start && path && path->starts_with("/") &&
      path->find("/../") == std::string::npos && !download.cancelled) {
    download.path = *path;
    auto start = std::move(download.start);
    start->Continue(*path, false);
  } else {
    download.stopped_by_user = download.stopped_by_user || operation == "stopDownload";
    download.cancelled = true;
    auto control = download.control;
    if (download.start && download.path.empty()) {
      // Dropping the unexecuted destination callback cancels before any file is written.
      auto start = std::move(download.start);
      bool again = download.stopped_by_user && GrantRetry(id, std::move(download.source));
      downloads_.erase(it);
      start = nullptr;
      if (control) control->Cancel();
      auto event = Message("progress");
      xpc_dictionary_set_int64(event, "id", id);
      xpc_dictionary_set_bool(event, "complete", false);
      xpc_dictionary_set_bool(event, "again", again);
      Engine::Shared().Send(event);
    } else if (control) {
      control->Cancel();
    }
  }
}

bool PageClient::CanDownload(CefRefPtr<CefBrowser> browser, const CefString& url, const CefString& method) {
  download_url_.clear();
  auto address = Parse(url);
  if ((pending_retry_ && (!pending_retry_->abandoned || pending_retry_->source == url.ToString())) ||
      !visible_ || closing_ || !address || address->scheme != "https" || method != "GET" ||
      !browser->GetFocusedFrame() || !browser->GetFocusedFrame()->IsMain() ||
      url.ToString().size() > message::kMaxAddressBytes || !proxy_guard_ ||
      ShouldCancelForProxy(url, *proxy_guard_)) return false;
  download_url_ = url.ToString();
  return true;
}

bool PageClient::OnBeforeDownload(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDownloadItem> item,
                                  const CefString& name, CefRefPtr<CefBeforeDownloadCallback> callback) {
  if (!item->IsValid()) return true;
  std::string approved;
  auto url = item->GetURL();
  auto original = item->GetOriginalUrl();
  uint32_t retry = 0;
  if (pending_retry_ && pending_retry_->source == original.ToString()) {
    auto pending = std::exchange(pending_retry_, std::nullopt);
    retry = pending->id;
    if (!pending->abandoned) approved = std::move(pending->source);
  } else {
    approved = std::exchange(download_url_, {});
  }
  if (approved.empty() || (!retry && !visible_) || closing_ || downloads_.size() >= 16 ||
      approved != url.ToString() || approved != original.ToString() || !proxy_guard_ ||
      ShouldCancelForProxy(url, *proxy_guard_) || downloads_.contains(item->GetId())) {
    if (retry) RejectRetry(retry);
    return true;  // Dropping the callback cancels the unapproved download.
  }
  auto& download = downloads_[item->GetId()];
  download.start = callback;
  download.source = approved;
  auto event = Message("download");
  xpc_dictionary_set_int64(event, "id", item->GetId());
  xpc_dictionary_set_int64(event, "retry", retry);
  xpc_dictionary_set_string(event, "url", approved.c_str());
  xpc_dictionary_set_string(event, "name", Bounded(name, 512).c_str());
  xpc_dictionary_set_string(event, "mime", Bounded(item->GetMimeType(), 256).c_str());
  Engine::Shared().Send(event);
  return true;
}

void PageClient::OnDownloadUpdated(CefRefPtr<CefBrowser>, CefRefPtr<CefDownloadItem> item,
                                   CefRefPtr<CefDownloadItemCallback> callback) {
  if (!item->IsValid()) return;
  auto it = downloads_.find(item->GetId());
  if (it == downloads_.end()) return;
  auto& download = it->second;
  if (item->IsInProgress() && (download.cancelled || !proxy_guard_ ||
                              ShouldCancelForProxy(item->GetURL(), *proxy_guard_))) {
    download.cancelled = true;
    callback->Cancel();
    return;
  }
  auto event = Message("progress");
  xpc_dictionary_set_int64(event, "id", item->GetId());
  xpc_dictionary_set_int64(event, "percent", item->GetPercentComplete());
  xpc_dictionary_set_int64(event, "received", item->GetReceivedBytes());
  if (item->IsInProgress()) {
    download.control = callback;
    xpc_dictionary_set_bool(event, "paused", item->IsPaused());
    xpc_dictionary_set_bool(event, "canPause", !download.path.empty());
  } else {
    bool success = item->IsComplete() && !download.cancelled && !download.path.empty() &&
                   item->GetFullPath().ToString() == download.path;
    bool again = (!download.cancelled || download.stopped_by_user) &&
                 GrantRetry(item->GetId(), std::move(download.source));
    xpc_dictionary_set_bool(event, "complete", success);
    xpc_dictionary_set_bool(event, "again", again);
    downloads_.erase(it);
  }
  Engine::Shared().Send(event);
}

void PageClient::OnFindResult(CefRefPtr<CefBrowser>, int, int count, const CefRect&, int, bool final) {
  if (!final || closing_) return;
  auto event = Message(message::kFindResult);
  xpc_dictionary_set_bool(event, "found", count > 0);
  Engine::Shared().Send(event);
}

void PageClient::CancelQuestions() {
  ++question_;
  auto picker = std::move(picker_);
  auto media = std::move(media_);
  if (picker) picker->Cancel();
  if (media) media->Cancel();
}

bool PageClient::SingleMainFrame() const {
  // CEF's picker API carries no frame identifier. Reject ambiguous requests.
  return browser_ && visible_ && !closing_ && browser_->GetFrameCount() == 1 &&
         browser_->GetFocusedFrame() && browser_->GetFocusedFrame()->IsMain();
}

bool PageClient::OnFileDialog(CefRefPtr<CefBrowser> browser, FileDialogMode mode, const CefString&,
                               const CefString&, const std::vector<CefString>&, const std::vector<CefString>&,
                               const std::vector<CefString>&, CefRefPtr<CefFileDialogCallback> callback) {
  auto url = browser->GetMainFrame()->GetURL();
  if (picker_ || media_ || !SingleMainFrame() || !url.ToString().starts_with("https://") ||
      (mode != FILE_DIALOG_OPEN && mode != FILE_DIALOG_OPEN_MULTIPLE)) {
    callback->Cancel();
    return true;
  }
  picker_ = callback;
  multiple_ = mode == FILE_DIALOG_OPEN_MULTIPLE;
  auto event = Message("upload");
  xpc_dictionary_set_int64(event, "id", ++question_);
  xpc_dictionary_set_string(event, "url", Bounded(url, message::kMaxAddressBytes).c_str());
  xpc_dictionary_set_bool(event, "multiple", multiple_);
  Engine::Shared().Send(event);
  return true;
}

void PageClient::Answer(xpc_object_t reply) {
  if (xpc_dictionary_get_int64(reply, "id") != question_) return;
  if (!visible_ || !xpc_dictionary_get_bool(reply, "accept")) return CancelQuestions();
  if (media_) {
    auto media = std::move(media_);
    media_granted_ = true;
    media->Continue(requested_);
  } else if (picker_) {
    auto list = xpc_dictionary_get_array(reply, "paths");
    if (!SingleMainFrame() || !list || !xpc_array_get_count(list) ||
        xpc_array_get_count(list) > (multiple_ ? 64 : 1)) return CancelQuestions();
    std::vector<CefString> paths;
    for (size_t i = 0; i < xpc_array_get_count(list); ++i) {
      const char* path = xpc_array_get_string(list, i);
      if (!path || path[0] != '/' || strnlen(path, 4097) > 4096) return CancelQuestions();
      paths.emplace_back(path);
    }
    auto picker = std::move(picker_);
    picker->Continue(paths);
  }
}

void PageClient::OnMediaAccessChange(CefRefPtr<CefBrowser>, bool video, bool audio) {
  if (!video && !audio) media_granted_ = false;
  auto event = Message("capture");
  xpc_dictionary_set_bool(event, "video", video);
  xpc_dictionary_set_bool(event, "audio", audio);
  Engine::Shared().Send(event);
}

bool PageClient::OnRequestMediaAccessPermission(CefRefPtr<CefBrowser> browser,
                                                CefRefPtr<CefFrame> frame,
                                                const CefString& origin,
                                                uint32_t requested,
                                                CefRefPtr<CefMediaAccessCallback> callback) {
  constexpr uint32_t devices = CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE | CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE;
  constexpr uint32_t screen = CEF_MEDIA_PERMISSION_DESKTOP_VIDEO_CAPTURE;
  // CEF accepts a video-only reply to getDisplayMedia with optional loopback audio.
  if (requested == (screen | CEF_MEDIA_PERMISSION_DESKTOP_AUDIO_CAPTURE)) requested = screen;
  auto source = Parse(origin);
  auto top = Parse(browser->GetMainFrame()->GetURL());
  if (!visible_ || closing_ || picker_ || media_ || !frame || !frame->IsMain() ||
      !source || !top || source->scheme != "https" || source->origin != top->origin ||
      !requested || (requested != screen && (requested & ~devices))) {
    callback->Cancel();
    return true;
  }
  media_ = callback;
  requested_ = requested;
  auto event = Message("media");
  xpc_dictionary_set_int64(event, "id", ++question_);
  xpc_dictionary_set_int64(event, "devices", requested);
  xpc_dictionary_set_string(event, "url", Bounded(origin, message::kMaxAddressBytes).c_str());
  Engine::Shared().Send(event);
  return true;
}

bool PageClient::OnShowPermissionPrompt(CefRefPtr<CefBrowser> browser,
                                        uint64_t prompt_id,
                                        const CefString& origin,
                                        uint32_t requested,
                                        CefRefPtr<CefPermissionPromptCallback> callback) {
  callback->Continue(CEF_PERMISSION_RESULT_DENY);
  return true;
}

bool PageClient::OnJSDialog(CefRefPtr<CefBrowser> browser,
                            const CefString& origin,
                            JSDialogType type,
                            const CefString& message_text,
                            const CefString& prompt,
                            CefRefPtr<CefJSDialogCallback> callback,
                            bool& suppress) {
  if (dialog_ || !visible_) {
    // One dialog at a time, and never from a page the person can't see.
    suppress = true;
    return false;
  }
  dialog_ = callback;
  xpc_object_t message = Message(message::kDialog);
  xpc_dictionary_set_string(message, "kind", DialogKind(type));
  xpc_dictionary_set_string(message, "message", Bounded(message_text, message::kMaxTextBytes).c_str());
  xpc_dictionary_set_string(message, "text", Bounded(prompt, message::kMaxTextBytes).c_str());
  xpc_dictionary_set_string(message, "site", Bounded(origin, message::kMaxAddressBytes).c_str());
  Engine::Shared().Send(message);
  return true;
}

bool PageClient::OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                                      const CefString& message_text,
                                      bool is_reload,
                                      CefRefPtr<CefJSDialogCallback> callback) {
  callback->Continue(true, CefString());  // Leaving a page is the person's choice, as in Plume's WebKit pages.
  return true;
}

void PageClient::OnResetDialogState(CefRefPtr<CefBrowser> browser) {
  if (dialog_) {
    dialog_ = nullptr;
    Engine::Shared().Send(Message(message::kDialogReply));
  }
}

void PageClient::OnBeforeContextMenu(CefRefPtr<CefBrowser> browser,
                                     CefRefPtr<CefFrame> frame,
                                     CefRefPtr<CefContextMenuParams> params,
                                     CefRefPtr<CefMenuModel> model) {
  // Plume shows a native menu instead of Chromium's.
  model->Clear();
  xpc_object_t message = Message(message::kMenu);
  xpc_dictionary_set_int64(message, "x", params->GetXCoord());
  xpc_dictionary_set_int64(message, "y", params->GetYCoord());
  xpc_dictionary_set_string(message, "link", Bounded(params->GetLinkUrl(), message::kMaxAddressBytes).c_str());
  xpc_dictionary_set_string(message, "selection",
                            Bounded(params->GetSelectionText(), message::kMaxTextBytes).c_str());
  xpc_dictionary_set_bool(message, "editable", params->IsEditable());
  xpc_dictionary_set_uint64(message, "flags", params->GetEditStateFlags());
  Engine::Shared().Send(message);
}

}  // namespace plume
