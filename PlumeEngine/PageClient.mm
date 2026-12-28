#include "PageClient.h"

#import <CommonCrypto/CommonDigest.h>

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <dispatch/dispatch.h>

#include <algorithm>
#include <charconv>
#include <cmath>
#include <iterator>
#include <filesystem>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include "Engine.h"
#include "LoginScript.h"
#include "Extensions.h"
#include "Messages.h"
#include "PageAccessibility.h"
#include "LocationScript.h"
#include "PasskeyScript.h"
#include "PullScript.h"
#include "include/base/cef_bind.h"
#include "include/base/cef_callback.h"
#include "include/cef_cookie.h"
#include "include/cef_parser.h"
#include "include/cef_preference.h"
#include "include/wrapper/cef_closure_task.h"
#if defined(PLUME_FIXTURES)
#include <libproc.h>
#include "include/cef_command_line.h"
#include "include/wrapper/cef_stream_resource_handler.h"
#endif
#include "include/cef_request_context.h"
#include "include/cef_ssl_status.h"

namespace plume {

namespace {

// Whether Chromium counts a certificate problem as an error. It uses bits on both sides of its harmless ones, and the
// two about revocation are minor.
bool CertificateError(cef_cert_status_t status) {
  constexpr uint32_t kMinor = CERT_STATUS_NO_REVOCATION_MECHANISM | CERT_STATUS_UNABLE_TO_CHECK_REVOCATION;
  return CefIsCertStatusError(static_cast<cef_cert_status_t>(status & ~kMinor));
}

constexpr int kErrorAborted = -3;
constexpr int kErrorEmptyAnswer = -379;

bool SecureEntry(CefRefPtr<CefNavigationEntry> entry) {
  bool secure = false;
  if (CefRefPtr<CefSSLStatus> status = entry->GetSSLStatus()) {
    const uint32_t mixed = SSL_CONTENT_DISPLAYED_INSECURE_CONTENT | SSL_CONTENT_RAN_INSECURE_CONTENT;
    secure = status->IsSecureConnection() && !CertificateError(status->GetCertStatus()) &&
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
  std::string host;
};

/// Splits an address, or returns nothing when it is empty or malformed.
///
/// A document or frame has no address until its first commit. CEF’s wrapper ends the whole engine when asked to
/// parse an empty one, even in Release, so check here before every call.
std::optional<Address> Parse(const CefString& url) {
  CefURLParts parts;
  if (url.empty() || !CefParseURL(url, parts)) {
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
  address.host = host;
  return address;
}

// A blob is valid only for the originating document's HTTPS authority. Never
// carry its transient identifier into the native download list.
bool DownloadAddress(const CefString& url, const std::string& document) {
  const auto text = url.ToString();
  if (text.size() > message::kMaxAddressBytes) return false;
  const bool blob = text.starts_with("blob:");
  const CefString address = blob ? CefString(text.substr(5)) : url;
  CefURLParts parts;
  if (address.empty() || !CefParseURL(address, parts) ||
      CefString(&parts.scheme) != "https" || !CefString(&parts.username).empty() ||
      !CefString(&parts.password).empty()) return false;
  if (!blob) return true;
  const auto source = Parse(document);
  const auto target = Parse(text.substr(5));
  return source && target && source->origin == target->origin;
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

// This extension is bundled and verified by Plume before the engine starts.
constexpr char kPreviewOrigin[] = "chrome-extension://lnkbokgeablfagfjmabdooaplcglffkf";
constexpr size_t kPreviewBytes = 512 * 1024;
constexpr size_t kPreviewJson = ((kPreviewBytes + 2) / 3) * 4 + 512;

CefRefPtr<CefDictionaryValue> PreviewDictionary(const void* data, size_t size, size_t limit) {
  if (!data || size == 0 || size > limit) return nullptr;
  auto value = CefParseJSON(data, size, JSON_PARSER_RFC);
  return value && value->GetType() == VTYPE_DICTIONARY ? value->GetDictionary() : nullptr;
}

double PreviewNumber(CefRefPtr<CefDictionaryValue> object, const char* key) {
  if (!object) return NAN;
  if (object->GetType(key) == VTYPE_DOUBLE) return object->GetDouble(key);
  if (object->GetType(key) == VTYPE_INT) return object->GetInt(key);
  return NAN;
}

PreviewProof::Picture PreviewPNG(CefRefPtr<CefDictionaryValue> result) {
  if (!result || result->GetType("data") != VTYPE_STRING) return {};
  auto data = result->GetString("data");
  if (data.length() > kPreviewJson) return {};
  auto binary = CefBase64Decode(data);
  if (!binary || binary->GetSize() < 24 || binary->GetSize() > kPreviewBytes) return {};
  PreviewProof::Picture picture(binary->GetSize());
  if (binary->GetData(picture.data(), picture.size(), 0) != picture.size()) return {};
  constexpr uint8_t signature[] = {137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 'I', 'H', 'D', 'R'};
  if (!std::equal(std::begin(signature), std::end(signature), picture.begin())) return {};
  auto dimension = [&picture](size_t offset) {
    uint32_t value = 0;
    for (size_t i = offset; i < offset + 4; ++i) value = (value << 8) | picture[i];
    return value;
  };
  const uint32_t width = dimension(16);
  const uint32_t height = dimension(20);
  if (!width || !height || width > 360 || height > 360) return {};
  return picture;
}

namespace {

// Deletes every cookie that one host can read, including those its parent domain shares with other subdomains.
// Chromium's own clearing by origin leaves the shared ones, and those often hold the sign-in.
class SiteCookies final : public CefCookieVisitor {
 public:
  SiteCookies(std::string host, CefRefPtr<CefCompletionCallback> done)
      : host_(std::move(host)), done_(std::move(done)) {}
  // Chromium releases the visitor after the last cookie, or at once when there are none.
  ~SiteCookies() override { done_->OnComplete(); }

  bool Visit(const CefCookie& cookie, int, int, bool& remove) override {
    std::string domain = CefString(&cookie.domain).ToString();
    if (domain.starts_with('.')) domain.erase(0, 1);
    remove = !domain.empty() && (host_ == domain || host_.ends_with("." + domain));
    return true;
  }

 private:
  const std::string host_;
  const CefRefPtr<CefCompletionCallback> done_;
  IMPLEMENT_REFCOUNTING(SiteCookies);
};

class Completion final : public CefCompletionCallback {
 public:
  explicit Completion(dispatch_block_t done) : done_(done) {}
  void OnComplete() override { dispatch_async(dispatch_get_main_queue(), done_); }

 private:
  const dispatch_block_t done_;
  IMPLEMENT_REFCOUNTING(Completion);
};

// Empties one origin's storage in the profile of an open page, and tells Plume whether Chromium confirmed it.
class SiteErasure final : public CefDevToolsMessageObserver {
 public:
  SiteErasure(CefRefPtr<CefBrowser> browser, std::string request)
      : browser_(std::move(browser)), request_(std::move(request)) {}

  void Start(const std::string& origin, std::string site) {
    site_ = std::move(site);
    registration_ = browser_->GetHost()->AddDevToolsMessageObserver(this);
    CefRefPtr<SiteErasure> self(this);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      self->Finish(false);
    });
    auto params = CefDictionaryValue::Create();
    params->SetString("origin", origin);
    params->SetString("storageTypes", "all");
    if (registration_) {
      message_id_ = browser_->GetHost()->ExecuteDevToolsMethod(0, "Storage.clearDataForOrigin", params);
    }
    if (!message_id_) Finish(false);
  }

  void OnDevToolsMethodResult(CefRefPtr<CefBrowser>, int id, bool success, const void*, size_t) override {
    if (id != message_id_) return;
    if (success) EraseCookies(); else Finish(false);
  }
  void OnDevToolsAgentDetached(CefRefPtr<CefBrowser>) override { Finish(false); }

 private:
  void EraseCookies() {
    const auto manager = browser_ ? browser_->GetHost()->GetRequestContext()->GetCookieManager(nullptr) : nullptr;
    if (!manager) return Finish(false);
    CefRefPtr<SiteErasure> self(this);
    CefRefPtr<CefCompletionCallback> saved(new Completion(^{ self->Finish(true); }));
    // The store works in order, so the deletions are done once it has written everything.
    CefRefPtr<CefCompletionCallback> visited(new Completion(^{
      if (!manager->FlushStore(saved)) self->Finish(false);
    }));
    if (!manager->VisitAllCookies(new SiteCookies(site_, visited))) Finish(false);
  }

  void Finish(bool ok) {
    if (!browser_) return;
    CefRefPtr<SiteErasure> self(this);
    browser_ = nullptr;
    registration_ = nullptr;
    auto reply = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(reply, message::kOperation, message::kErased);
    xpc_dictionary_set_string(reply, "request", request_.c_str());
    xpc_dictionary_set_bool(reply, "ok", ok);
    Engine::Shared().Send(reply);
  }

  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefRegistration> registration_;
  const std::string request_;
  std::string site_;
  int message_id_ = 0;
  IMPLEMENT_REFCOUNTING(SiteErasure);
};

}  // namespace

PreviewProof::PreviewProof(CefRefPtr<CefBrowser> browser, double scale, Completion complete)
    : browser_(std::move(browser)), complete_(std::move(complete)), scale_(scale) {}

void PreviewProof::Start() {
  if (!browser_ || !browser_->IsValid()) {
    Finish();
    return;
  }
  registration_ = browser_->GetHost()->AddDevToolsMessageObserver(this);
  if (!registration_) {
    Finish();
    return;
  }
  CefRefPtr<PreviewProof> self(this);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    self->Cancel();
  });
  Send(Step::kRuntime, "Runtime.enable");
}

void PreviewProof::Cancel() {
  Finish();
}

void PreviewProof::Send(Step step, const char* method, CefRefPtr<CefDictionaryValue> params) {
  if (!complete_) return;
  step_ = step;
  message_id_ = browser_->GetHost()->ExecuteDevToolsMethod(0, method, params);
  if (!message_id_) Finish();
}

void PreviewProof::Evaluate(Step step) {
  auto params = CefDictionaryValue::Create();
  params->SetString("uniqueContextId", selected_);
  // The only expression accepted by the bridge is a constant in the verified extension's world.
  params->SetString("expression", "globalThis[Symbol.for('Plume.canPreview')]?.() === true");
  params->SetBool("returnByValue", true);
  params->SetBool("silent", true);
  params->SetDouble("timeout", 1000);
  Send(step, "Runtime.evaluate", params);
}

void PreviewProof::Finish(Picture picture) {
  if (!complete_) return;
  CefRefPtr<PreviewProof> self(this);
  auto completion = std::move(complete_);
  picture_.clear();
  contexts_.clear();
  selected_.clear();
  if (registration_ && browser_ && browser_->IsValid()) {
    (void)browser_->GetHost()->ExecuteDevToolsMethod(0, "Runtime.disable", nullptr);
  }
  registration_ = nullptr;
  browser_ = nullptr;
  completion(std::move(picture));
}

void PreviewProof::OnDevToolsAgentDetached(CefRefPtr<CefBrowser> browser) {
  if (browser_ && browser_->IsSame(browser)) {
    registration_ = nullptr;
    Finish();
  }
}

void PreviewProof::OnDevToolsEvent(CefRefPtr<CefBrowser> browser, const CefString& method,
                                  const void* params, size_t size) {
  if (!complete_ || !browser_ || !browser_->IsSame(browser)) return;
  if (method == "Runtime.executionContextsCleared" || method == "Runtime.executionContextDestroyed") {
    Finish();
    return;
  }
  if (method != "Runtime.executionContextCreated") return;
  auto value = PreviewDictionary(params, size, 16384);
  auto context = value ? value->GetDictionary("context") : nullptr;
  if (!context) {
    Finish();
    return;
  }
  std::string origin = context->GetString("origin").ToString();
  if (origin != kPreviewOrigin && origin != std::string(kPreviewOrigin) + "/") return;
  auto auxiliary = context->GetDictionary("auxData");
  if (!auxiliary || auxiliary->GetType("isDefault") != VTYPE_BOOL || auxiliary->GetBool("isDefault") ||
      auxiliary->GetString("type") != "isolated") {
    Finish();
    return;
  }
  std::string frame = auxiliary->GetString("frameId").ToString();
  std::string unique = context->GetString("uniqueId").ToString();
  if (frame.empty() || frame.size() > 128 || unique.empty() || unique.size() > 128 ||
      contexts_.size() >= 64 || !selected_.empty()) {
    Finish();
    return;
  }
  contexts_.push_back({std::move(frame), std::move(unique)});
}

void PreviewProof::OnDevToolsMethodResult(CefRefPtr<CefBrowser> browser, int id, bool success,
                                         const void* result, size_t size) {
  if (!complete_ || !browser_ || !browser_->IsSame(browser) || id != message_id_) return;
  if (!success) {
    Finish();
    return;
  }
  switch (step_) {
    case Step::kRuntime:
      Send(Step::kFrame, "Page.getFrameTree");
      return;
    case Step::kFrame: {
      auto value = PreviewDictionary(result, size, 65536);
      auto tree = value ? value->GetDictionary("frameTree") : nullptr;
      auto frame = tree ? tree->GetDictionary("frame") : nullptr;
      const std::string root = frame ? frame->GetString("id").ToString() : std::string();
      if (!root.empty()) {
        for (const auto& context : contexts_) {
          if (context.frame != root) continue;
          if (!selected_.empty()) {
            Finish();
            return;
          }
          selected_ = context.unique;
        }
      }
      if (selected_.empty()) {
        Finish();
        return;
      }
      Evaluate(Step::kBefore);
      return;
    }
    case Step::kBefore:
    case Step::kAfter: {
      auto value = PreviewDictionary(result, size, 16384);
      auto checked = value ? value->GetDictionary("result") : nullptr;
      if (!checked || value->HasKey("exceptionDetails") || checked->GetString("type") != "boolean" ||
          checked->GetType("value") != VTYPE_BOOL || !checked->GetBool("value")) {
        Finish();
        return;
      }
      if (step_ == Step::kAfter) {
        Finish(std::move(picture_));
      } else {
        Send(Step::kMetrics, "Page.getLayoutMetrics");
      }
      return;
    }
    case Step::kMetrics: {
      auto value = PreviewDictionary(result, size, 16384);
      auto viewport = value ? value->GetDictionary("cssVisualViewport") : nullptr;
      const double x = PreviewNumber(viewport, "pageX");
      const double y = PreviewNumber(viewport, "pageY");
      const double width = PreviewNumber(viewport, "clientWidth");
      const double height = PreviewNumber(viewport, "clientHeight");
      if (!std::isfinite(x) || !std::isfinite(y) || std::abs(x) > 1e8 || std::abs(y) > 1e8 ||
          !std::isfinite(width) || !std::isfinite(height) || width < 1 || height < 1 ||
          width > message::kMaxViewPoints * 4 || height > message::kMaxViewPoints * 4) {
        Finish();
        return;
      }
      auto clip = CefDictionaryValue::Create();
      clip->SetDouble("x", x);
      clip->SetDouble("y", y);
      clip->SetDouble("width", width);
      clip->SetDouble("height", height);
      clip->SetDouble("scale", std::min(1.0, 359.0 / std::max(width, height) / scale_));
      auto params = CefDictionaryValue::Create();
      params->SetString("format", "png");
      params->SetBool("fromSurface", true);
      params->SetBool("captureBeyondViewport", false);
      params->SetDictionary("clip", clip);
      Send(Step::kScreenshot, "Page.captureScreenshot", params);
      return;
    }
    case Step::kScreenshot: {
      picture_ = PreviewPNG(PreviewDictionary(result, size, kPreviewJson));
      if (picture_.empty()) {
        Finish();
      } else {
        Evaluate(Step::kAfter);
      }
      return;
    }
  }
}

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
  settings.windowless_frame_rate = rate_;
  settings.background_color = 0xFFFFFFFF;

  // Plume chooses the first address with the same rules as every later visit.
  std::string first = "about:blank";
  if (auto address = Parse(url); address && address->scheme == "https") {
    first = url;
  }
  auto extra = CefDictionaryValue::Create();
  extra->SetBool("allowPeers", allow_peers);
  extra->SetBool("passkeys", passkeys);
  extra->SetBool("location", location);
  started_ = CefBrowserHost::CreateBrowser(window, this, first, settings, extra, context);
  return started_;
}

void PageClient::Close() {
  if (closing_) {
    return;
  }
  closing_ = true;
  EndMicrophone();
  if (lookup_) std::exchange(lookup_, nullptr)->Cancel();
  InvalidatePreview();
  CancelQuestions();
  CancelSignIn();
  download_navigation_.reset();
  download_approval_.reset();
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
  if (operation == "saveResource") {
    const auto destination = ReadString(message, "url", message::kMaxAddressBytes);
    const auto document = ReadString(message, "document", message::kMaxAddressBytes);
    auto main = browser_->GetMainFrame();
    auto focused = browser_->GetFocusedFrame();
    const auto entry = host->GetVisibleNavigationEntry();
    if (assistant_url || !visible_ || closing_ || !main || !focused || !focused->IsMain() ||
        !document || !destination || !document->starts_with("https://") ||
        !destination->starts_with("https://") || main->GetURL().ToString() != *document ||
        !entry || !entry->IsValid() || entry->GetURL().ToString() != *document || !SecureEntry(entry) ||
        !DownloadAddress(*destination, *document) || !proxy_guard_ ||
        ShouldCancelForProxy(*document, *proxy_guard_) || ShouldCancelForProxy(*destination, *proxy_guard_) ||
        pending_retry_ || downloads_.size() >= 16) return;
    // StartDownload bypasses CanDownload. Only the exact foreground document and GET may finish.
    download_approval_ = DownloadIntent{*destination, *destination, *document, false};
    download_approval_->expires = std::chrono::steady_clock::now() + std::chrono::seconds(10);
    host->StartDownload(*destination);
  } else if (operation == message::kCopyImage) {
    CopyImage();
  } else if (operation == "lookupReply") {
    if (lookup_ && xpc_dictionary_get_int64(message, "id") == lookup_id_) {
      auto callback = std::exchange(lookup_, nullptr);
      if (xpc_dictionary_get_bool(message, "allow")) callback->Continue();
      else callback->Cancel();
    }
  } else if (operation == "preview") {
    RequestPreview(message);
  } else if (operation == "answer") {
    Answer(message);
  } else if (operation == "destination" || operation == "cancelDownload" ||
             operation == "pauseDownload" || operation == "resumeDownload" ||
             operation == "downloadAgain" || operation == "abandonDownloadAgain" ||
             operation == "stopDownload" || operation == "forgetDownloadAgain") {
    DownloadRequest(operation, message);
  } else if (operation == message::kNavigate || operation == message::kBack ||
             operation == message::kForward || operation == message::kReload || operation == message::kStop) {
    // Invalidate before CEF begins processing a replacement navigation.
    download_navigation_.reset();
    download_approval_.reset();
    CancelDownloadHandoffs();
    if (operation == message::kNavigate) Navigate(message);
    else if (operation == message::kBack) browser_->GoBack();
    else if (operation == message::kForward) browser_->GoForward();
    else if (operation == message::kReload) browser_->Reload();
    else browser_->StopLoad();
  } else if (operation == message::kClearSite) {
    ClearSite(message);
  } else if (operation == message::kResize) {
    Resize(message);
  } else if (operation == message::kVisible) {
    visible_ = xpc_dictionary_get_bool(message, "value");
    host->WasHidden(!visible_ || covered_);
    view_.Restart();
    if (!visible_) {
      menu_picture_.reset();
      copying_.clear();
      CancelQuestions();
      CancelSignIn();
      EndDrag(CefMouseEvent(), false);
      download_navigation_.reset();
      download_approval_.reset();
      CancelDownloadHandoffs();
      host->SendCaptureLostEvent();
    }
  } else if (operation == message::kCovered) {
    covered_ = xpc_dictionary_get_bool(message, "value");
    host->WasHidden(!visible_ || covered_);
    view_.Restart();
  } else if (operation == message::kOutline) {
    outline_ = xpc_dictionary_get_bool(message, "value");
    host->SetAccessibilityState(outline_ ? STATE_ENABLED : STATE_DISABLED);
  } else if (operation == message::kFullScreen) {
    // Plume has already restored the size, so Chromium must not wait for another resize to tell the page.
    host->ExitFullscreen(false);
  } else if (operation == message::kFocus) {
    host->SetFocus(xpc_dictionary_get_bool(message, "value"));
  } else if (operation == message::kMouse) {
    Mouse(message);
  } else if (operation == message::kDrag) {
    DragFiles(message);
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
  } else if (operation == message::kPrint) {
    Print(message);
  } else if (operation == message::kLogin) {
    Login(message);
  } else if (operation == message::kPull) {
    Pull(message);
  } else if (operation == message::kPasskey) {
    PasskeyAnswer(message);
  } else if (operation == message::kLocation) {
    LocationAnswer(message);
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
  } else if (operation == message::kCertificate) {
    if (auto found = certificates_.extract(xpc_dictionary_get_int64(message, "id"))) {
      const auto& request = found.mapped();
      const auto position = xpc_dictionary_get_value(message, "position");
      const int64_t index = position && xpc_get_type(position) == XPC_TYPE_INT64 ? xpc_int64_get_value(position) : -1;
      const bool chosen = index >= 0 && index < static_cast<int64_t>(request.certificates.size());
      request.callback->Select(chosen ? request.certificates[index] : nullptr);
    }
  } else if (operation == message::kSignIn) {
    if (auto sign_in = std::exchange(sign_in_, nullptr)) {
      ProxySecret answer;
      answer.username = ReadString(message, "user", message::kMaxCredentialBytes).value_or(std::string());
      answer.password = ReadString(message, "password", message::kMaxCredentialBytes).value_or(std::string());
      if (visible_ && xpc_dictionary_get_bool(message, "accept") && !answer.username.empty()) {
        sign_in->Continue(answer.username, answer.password);
      } else {
        sign_in->Cancel();
      }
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

void PageClient::ClearSite(xpc_object_t message) {
  const auto request = ReadString(message, "request", 36);
  const auto url = ReadString(message, "url", message::kMaxAddressBytes);
  if (!request || !IsSpaceIdentifier(*request)) return;
  const auto frame = browser_->GetMainFrame();
  const auto address = url ? Parse(*url) : std::nullopt;
  // Only the website the person is looking at. Plume named the page it showed when they agreed.
  if (!address || address->scheme != "https" || !frame || !frame->IsValid() || frame->GetURL().ToString() != *url) {
    auto reply = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(reply, message::kOperation, message::kErased);
    xpc_dictionary_set_string(reply, "request", request->c_str());
    xpc_dictionary_set_bool(reply, "ok", false);
    return Engine::Shared().Send(reply);
  }
  CefRefPtr<SiteErasure> erasure(new SiteErasure(browser_, *request));
  erasure->Start(address->origin, address->host);
}

std::optional<std::string> PageClient::PreviewAddress() const {
  if (!allow_previews || closing_ || !preview_committed_ || !browser_ || !browser_->IsValid() ||
      browser_->IsLoading() || dialog_ || picker_ || media_ || media_granted_ ||
      preview_capture_active_ || !http_origin_.empty() || !popup_rect_.IsEmpty()) {
    return std::nullopt;
  }
  auto frame = browser_->GetMainFrame();
  auto entry = browser_->GetHost()->GetVisibleNavigationEntry();
  if (!frame || !frame->IsValid() || !entry || !entry->IsValid() || !SecureEntry(entry)) return std::nullopt;
  const auto url = frame->GetURL();
  const auto address = Parse(url);
  if (!address || address->scheme != "https" || entry->GetURL() != url ||
      url.length() > message::kMaxAddressBytes) {
    return std::nullopt;
  }
  return url.ToString();
}

void PageClient::ReplyPreview(int64_t id, int64_t revision, const PreviewProof::Picture& picture) {
  auto reply = Message("preview");
  xpc_dictionary_set_int64(reply, "id", id);
  xpc_dictionary_set_int64(reply, "revision", revision);
  xpc_dictionary_set_bool(reply, "allowed", !picture.empty());
  if (!picture.empty()) xpc_dictionary_set_data(reply, "png", picture.data(), picture.size());
  Engine::Shared().Send(reply);
}

void PageClient::RequestPreview(xpc_object_t request) {
  auto id_value = xpc_dictionary_get_value(request, "id");
  auto revision_value = xpc_dictionary_get_value(request, "revision");
  if (!id_value || xpc_get_type(id_value) != XPC_TYPE_INT64) return;
  const int64_t id = xpc_int64_get_value(id_value);
  if (id <= 0) return;
  const int64_t revision = preview_revision_;
  auto address = PreviewAddress();
  const auto requested = ReadString(request, "url", message::kMaxAddressBytes);
  if (!address || address != requested || preview_ || !revision_value ||
      xpc_get_type(revision_value) != XPC_TYPE_INT64 ||
      xpc_int64_get_value(revision_value) != revision) {
    ReplyPreview(id, revision, {});
    return;
  }
  CefRefPtr<PageClient> self(this);
  preview_ = new PreviewProof(browser_, scale_, [self, id, revision, address = *address](PreviewProof::Picture picture) {
    self->preview_ = nullptr;
    if (self->preview_revision_ != revision || self->PreviewAddress() != address) picture.clear();
    self->ReplyPreview(id, revision, picture);
  });
  preview_->Start();
}

void PageClient::InvalidatePreview() {
  ++preview_revision_;
  if (preview_) preview_->Cancel();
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

void PageClient::ReadRate(xpc_object_t message) {
  int rate = 0;
  if (!ReadInt(message, "rate", 60, message::kMaxRate, rate) || rate == rate_) return;
  rate_ = rate;
  if (browser_) browser_->GetHost()->SetWindowlessFrameRate(rate);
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
  ReadRate(message);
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

  // Chromium expects drag events instead of mouse events until the button is released.
  if (*kind != "wheel") {
    pointer_ = event;
    held_ = (event.modifiers & EVENTFLAG_LEFT_MOUSE_BUTTON) && *kind != "up";
  }
  if (*kind == "down") pressed_at_ = std::chrono::steady_clock::now();
  if (drop_at_ && *kind == "down") EndDrag(*drop_at_, true);
  if (dragged_ && *kind != "wheel") {
    if (drop_at_) return;
    if (*kind == "up") DropDrag(event);
    else if (*kind == "down") EndDrag(event, false);
    else MoveDrag(event);
    return;
  }
  if (*kind == "move" || *kind == "leave") {
    host->SendMouseMoveEvent(event, *kind == "leave");
  } else if (*kind == "down" || *kind == "up") {
    int button = 0;
    int clicks = 1;
    if (!ReadInt(message, "button", MBT_LEFT, MBT_RIGHT, button)) {
      return;
    }
    ReadInt(message, "clicks", 1, 3, clicks);
    if (*kind == "down") NotePress(event);
    host->SendMouseClickEvent(event, static_cast<cef_mouse_button_type_t>(button), *kind == "up", clicks);
  } else if (*kind == "wheel") {
    double dx = 0;
    double dy = 0;
    ReadDouble(message, "dx", -100000, 100000, dx);
    ReadDouble(message, "dy", -100000, 100000, dy);
    host->SendMouseWheelEvent(event, static_cast<int>(std::lround(dx)), static_cast<int>(std::lround(dy)));
  }
}

// MARK: Printing

namespace {

/// Tells the page once Chromium has finished with its PDF.
class PrintResult final : public CefPdfPrintCallback {
 public:
  PrintResult(CefRefPtr<PageClient> page, int64_t id) : page_(page), id_(id) {}
  void OnPdfPrintFinished(const CefString&, bool ok) override { page_->Printed(id_, ok); }

 private:
  const CefRefPtr<PageClient> page_;
  const int64_t id_;
  IMPLEMENT_REFCOUNTING(PrintResult);
};

class PictureResult final : public CefDownloadImageCallback {
 public:
  PictureResult(CefRefPtr<PageClient> page, int64_t id) : page_(page), id_(id) {}
  void OnDownloadImageFinished(const CefString&, int, CefRefPtr<CefImage> image) override {
    page_->CopiedImage(id_, image);
  }

 private:
  const CefRefPtr<PageClient> page_;
  const int64_t id_;
  IMPLEMENT_REFCOUNTING(PictureResult);
};

/// Whether a picture may be fetched again for a copy: a secure or same-site address, or one inside the page itself.
bool CopiableImage(const std::string& url, const std::string& document) {
  return url.starts_with("data:image/") || DownloadAddress(url, document);
}

/// The pixels Chromium decoded as a PNG ready to send, or nullptr when they don't fit the limits.
xpc_object_t EncodePNG(CefRefPtr<CefBinaryValue> pixels, int width, int height) {
  if (!pixels || width <= 0 || height <= 0 || width > message::kMaxPictureSide || height > message::kMaxPictureSide) {
    return nullptr;
  }
  const size_t row = static_cast<size_t>(width) * 4;
  const size_t size = row * static_cast<size_t>(height);
  if (pixels->GetSize() != size) return nullptr;
  @autoreleasepool {
    NSMutableData* png = [NSMutableData data];
    // The provider borrows the bytes, and `pixels` outlives every user of it here.
    CGDataProviderRef provider = CGDataProviderCreateWithData(nullptr, pixels->GetRawData(), size, nullptr);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef picture =
        CGImageCreate(static_cast<size_t>(width), static_cast<size_t>(height), 8, 32, row, space,
                      static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Little) |
                          static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedFirst),
                      provider, nullptr, false, kCGRenderingIntentDefault);
    CGImageDestinationRef file =
        CGImageDestinationCreateWithData((__bridge CFMutableDataRef)png, CFSTR("public.png"), 1, nullptr);
    bool done = false;
    if (picture && file) {
      CGImageDestinationAddImage(file, picture, nullptr);
      done = CGImageDestinationFinalize(file);
    }
    if (file) CFRelease(file);
    CGImageRelease(picture);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    if (!done || !png.length || png.length > message::kMaxPictureBytes) return nullptr;
    return xpc_data_create(png.bytes, png.length);
  }
}

}  // namespace

void PageClient::CopyImage() {
  const auto picture = std::exchange(menu_picture_, std::nullopt);
  const auto main = browser_->GetMainFrame();
  if (!picture || assistant_url || !visible_ || closing_ || !main || main->GetURL().ToString() != picture->document ||
      !proxy_guard_ || ShouldCancelForProxy(picture->url, *proxy_guard_)) {
    Engine::Shared().Send(Message(message::kCopyImage));
    return;
  }
  copying_ = picture->document;
  // Chromium uses its cache and the page's own cookies and proxy, as it did when it showed the picture.
  browser_->GetHost()->DownloadImage(picture->url, false, message::kMaxPictureSide, false,
                                     new PictureResult(this, ++copy_id_));
}

void PageClient::CopiedImage(int64_t id, CefRefPtr<CefImage> image) {
  if (id != copy_id_ || copying_.empty()) return;
  int width = 0;
  int height = 0;
  const auto pixels = image && !image->IsEmpty()
                          ? image->GetAsBitmap(1, CEF_COLOR_TYPE_BGRA_8888, CEF_ALPHA_TYPE_PREMULTIPLIED, width, height)
                          : nullptr;
  // A large photo takes a second or two. This thread serves every page, so another one does it.
  CefPostTask(TID_FILE_USER_VISIBLE, base::BindOnce(
                                         [](CefRefPtr<PageClient> page, int64_t id, CefRefPtr<CefBinaryValue> pixels,
                                            int width, int height) {
                                           CefPostTask(TID_UI, base::BindOnce(&PageClient::SendPicture, page, id,
                                                                              EncodePNG(pixels, width, height)));
                                         },
                                         CefRefPtr<PageClient>(this), id, pixels, width, height));
}

void PageClient::SendPicture(int64_t id, xpc_object_t png) {
  if (id != copy_id_ || copying_.empty()) return;
  const auto document = std::exchange(copying_, {});
  if (closing_ || !browser_) return;
  auto event = Message(message::kCopyImage);
  const auto main = browser_->GetMainFrame();
  if (png && visible_ && main && main->GetURL().ToString() == document) {
    xpc_dictionary_set_value(event, "picture", png);
  }
  Engine::Shared().Send(event);
}

void PageClient::Print(xpc_object_t message) {
  const int64_t id = xpc_dictionary_get_int64(message, "id");
  if (id < 1) return;
  double width = 0, height = 0;
  const auto folder = StagingObject(xpc_dictionary_get_value(message, message::kDirectory), true);
  const auto prefix = "PlumeUpload-" + identifier_ + "-";
  const auto name = folder ? folder->filename().string() : std::string();
  const auto page = browser_->GetMainFrame()->GetURL().ToString();
  struct stat info{};
  // Paper sizes are in inches. Chromium creates the only file in this folder.
  if (closing_ || !visible_ || assistant_url || browser_->IsLoading() || !name.starts_with(prefix) ||
      !IsSpaceIdentifier(name.substr(prefix.size())) ||
      ReadString(message, "url", message::kMaxAddressBytes) != page ||
      !ReadDouble(message, "width", 1, 200, width) || !ReadDouble(message, "height", 1, 200, height) ||
      lstat((*folder / "Page.pdf").c_str(), &info) == 0 || errno != ENOENT) {
    return Printed(id, false);
  }
  CefPdfPrintSettings settings;
  settings.paper_width = width;
  settings.paper_height = height;
  settings.prefer_css_page_size = true;
  browser_->GetHost()->PrintToPDF((*folder / "Page.pdf").string(), settings, new PrintResult(this, id));
}

void PageClient::Printed(int64_t id, bool ok) {
  auto event = Message(message::kPrint);
  xpc_dictionary_set_int64(event, "id", id);
  xpc_dictionary_set_bool(event, "value", ok);
  Engine::Shared().Send(event);
}

bool PageClient::OnProcessMessageReceived(CefRefPtr<CefBrowser>,
                                          CefRefPtr<CefFrame> frame,
                                          CefProcessId source,
                                          CefRefPtr<CefProcessMessage> message) {
  if (source != PID_RENDERER || !message) return false;
  if (message->GetName() == message::kLogin) {
    if (!closing_ && visible_ && !assistant_url && frame && frame->IsMain()) LoginReport(message->GetArgumentList());
    return true;
  }
  if (message->GetName() == message::kPull) {
    if (!closing_ && visible_ && frame && frame->IsMain()) {
      auto event = Message(message::kPull);
      xpc_dictionary_set_int64(event, "id", message->GetArgumentList()->GetInt(0));
      xpc_dictionary_set_bool(event, "value", message->GetArgumentList()->GetBool(1));
      Engine::Shared().Send(event);
    }
    return true;
  }
  if (message->GetName() == message::kPasskey) {
    if (!closing_ && passkeys && !assistant_url && frame && frame->IsMain()) {
      PasskeyCall(frame, message->GetArgumentList());
    }
    return true;
  }
  if (message->GetName() == message::kLocation) {
    if (!closing_ && location && !assistant_url && frame && frame->IsMain()) {
      LocationCall(frame, message->GetArgumentList());
    }
    return true;
  }
  if (message->GetName() == message::kSpot) {
    const auto list = message->GetArgumentList();
    if (!frame || !frame->IsMain()) return true;
    const int question = list->GetInt(0);
    if (drop_ && question && question == drop_->question) {
      if (list->GetBool(1)) Deliver();
      else LeaveDrop();
    } else if (presses_.erase(question)) {
      if (!list->GetBool(1)) NoteEmbeddedInput();
      DecidePicker();
    }
    return true;
  }
  if (message->GetName() == message::kTouched) {
    const auto waiting = frame ? touched_.find(frame->GetIdentifier().ToString()) : touched_.end();
    if (waiting != touched_.end() && waiting->second == message->GetArgumentList()->GetInt(0)) {
      touched_.erase(waiting);
      embedded_input_at_ = std::chrono::steady_clock::now();
    }
    return true;
  }
  if (message->GetName() == message::kSecret) {
    if (frame) SecretFocus(frame->GetIdentifier().ToString(), message->GetArgumentList()->GetBool(0));
    return true;
  }
  if (message->GetName() == message::kPlayback) {
    // Players often sit in an embedded frame. One report is enough for a document.
    if (!closing_ && !assistant_url && frame && !std::exchange(playback_refused_, true)) {
      Engine::Shared().Send(Message(message::kPlayback));
    }
    return true;
  }
  if (message->GetName() != message::kPrint) return false;
  const bool pressed = std::chrono::steady_clock::now() - pressed_at_ < std::chrono::seconds(5);
  if (closing_ || !visible_ || assistant_url || !frame || !frame->IsMain() || (asked_to_print_ && !pressed)) {
    return true;
  }
  asked_to_print_ = true;
  if (load_in_progress_) print_waiting_ = true;
  else Engine::Shared().Send(Message(message::kPrint));
  return true;
}

void PageClient::Pull(xpc_object_t message) {
  const int64_t id = xpc_dictionary_get_int64(message, "id");
  double x = 0, y = 0;
  const auto frame = browser_->GetMainFrame();
  if (id <= 0 || id > INT32_MAX || closing_ || !visible_ || assistant_url || !frame || !frame->IsValid() ||
      !ReadDouble(message, "x", -message::kMaxViewPoints, message::kMaxViewPoints, x) ||
      !ReadDouble(message, "y", -message::kMaxViewPoints, message::kMaxViewPoints, y)) {
    return;
  }
  auto question = CefProcessMessage::Create(message::kPull);
  question->GetArgumentList()->SetInt(0, static_cast<int>(id));
  question->GetArgumentList()->SetDouble(1, x / std::max(1, width_));
  question->GetArgumentList()->SetDouble(2, y / std::max(1, height_));
  frame->SendProcessMessage(PID_RENDERER, question);
}

// MARK: Logins

void PageClient::Login(xpc_object_t message) {
  const auto kind = ReadString(message, "kind", 16);
  const auto frame = browser_->GetMainFrame();
  if (!kind || closing_ || !visible_ || assistant_url || !frame || !frame->IsValid() ||
      !frame->GetURL().ToString().starts_with("https://")) {
    return;
  }
  auto request = CefProcessMessage::Create(message::kLogin);
  auto list = request->GetArgumentList();
  list->SetString(0, *kind);
  if (*kind == "asks" || *kind == "fill") {
    const auto id = ReadString(message, "id", 64);
    if (!id) return;
    list->SetString(1, *id);
  }
  if (*kind == "fill") {
    int index = 2;
    for (auto key : {"name", "password", "origin"}) {
      const auto text = ReadString(message, key, message::kMaxLoginBytes);
      if (!text) return;
      list->SetString(index++, *text);
    }
    // A password never enters the process of another site, even if the page moved on since the person decided.
    const auto wanted = Parse(list->GetString(4)), open = Parse(frame->GetURL());
    if (!wanted || !open || wanted->scheme != "https" || wanted->origin != open->origin) return;
  }
  frame->SendProcessMessage(PID_RENDERER, request);
}

void PageClient::LoginReport(CefRefPtr<CefListValue> list) {
  const std::string kind = list->GetString(0);
  auto event = Message(message::kLogin);
  xpc_dictionary_set_string(event, "kind", kind.c_str());
  if (kind == "found") {
    int index = 1;
    for (auto key : {"x", "y", "width", "height"}) xpc_dictionary_set_double(event, key, list->GetDouble(index++));
    for (auto key : {"named", "secret"}) xpc_dictionary_set_bool(event, key, list->GetBool(index++));
  } else if (kind == "typed") {
    int index = 1;
    for (auto key : {"name", "password", "origin"}) {
      const std::string text = list->GetString(index++);
      // A cut password would be saved wrong.
      if (text.size() > message::kMaxLoginBytes || text.find('\0') != std::string::npos) return;
      xpc_dictionary_set_string(event, key, text.c_str());
    }
  } else if (kind == "answer") {
    xpc_dictionary_set_string(event, "id", Bounded(list->GetString(1), 64).c_str());
    xpc_dictionary_set_bool(event, "value", list->GetBool(2));
  } else if (kind != "gone") {
    return;
  }
  Engine::Shared().Send(event);
}

// MARK: Passkeys

void PageClient::PasskeyCall(CefRefPtr<CefFrame> frame, CefRefPtr<CefListValue> list) {
  const std::string id = list->GetString(0), text = list->GetString(1), url = frame->GetURL();
  if (!url.starts_with("https://") || url.size() > message::kMaxAddressBytes || id.size() > 64 ||
      text.size() > message::kMaxPasskeyBytes) {
    return;
  }
  auto event = Message(message::kPasskey);
  xpc_dictionary_set_string(event, "id", id.c_str());
  xpc_dictionary_set_string(event, "text", text.c_str());
  xpc_dictionary_set_string(event, "url", url.c_str());
  xpc_dictionary_set_bool(event, "clicked", list->GetBool(2));
  Engine::Shared().Send(event);
}

void PageClient::PasskeyAnswer(xpc_object_t message) {
  const auto id = ReadString(message, "id", 64), text = ReadString(message, "text", message::kMaxPasskeyBytes);
  const auto frame = browser_->GetMainFrame();
  if (!id || !text || closing_ || !frame || !frame->IsValid()) return;
  // The identifier is random and belongs to one document, so a newer document ignores a late answer.
  auto answer = CefProcessMessage::Create(message::kPasskey);
  answer->GetArgumentList()->SetString(0, *id);
  answer->GetArgumentList()->SetString(1, *text);
  frame->SendProcessMessage(PID_RENDERER, answer);
}

// MARK: Location

void PageClient::LocationCall(CefRefPtr<CefFrame> frame, CefRefPtr<CefListValue> list) {
  const std::string id = list->GetString(0), url = frame->GetURL();
  if (!url.starts_with("https://") || url.size() > message::kMaxAddressBytes || id.empty() || id.size() > 64) return;
  auto event = Message(message::kLocation);
  xpc_dictionary_set_string(event, "id", id.c_str());
  xpc_dictionary_set_string(event, "url", url.c_str());
  xpc_dictionary_set_bool(event, "value", list->GetBool(1));
  xpc_dictionary_set_bool(event, "precise", list->GetBool(2));
  Engine::Shared().Send(event);
}

void PageClient::LocationAnswer(xpc_object_t message) {
  const auto id = ReadString(message, "id", 64), kind = ReadString(message, "kind", 16),
             site = ReadString(message, "site", message::kMaxAddressBytes);
  const auto frame = browser_->GetMainFrame();
  if (!location || closing_ || !id || !kind || !site || !frame || !frame->IsValid()) return;
  // The identifier belongs to one document. The address also keeps a position from a page that replaced it.
  const auto asked = Parse(*site), open = Parse(frame->GetURL());
  if (!asked || !open || asked->scheme != "https" || asked->origin != open->origin) return;
  auto answer = CefProcessMessage::Create(message::kLocation);
  auto list = answer->GetArgumentList();
  list->SetString(0, *id);
  list->SetString(1, *kind);
  if (*kind == "position") {
    struct Part {
      const char* name;
      double low, high;
      bool required;
    };
    constexpr Part parts[] = {{"latitude", -90, 90, true},   {"longitude", -180, 180, true},
                              {"accuracy", 0, 1e8, true},    {"altitude", -1e6, 1e6, false},
                              {"altitudeAccuracy", 0, 1e6, false}, {"heading", 0, 360, false},
                              {"speed", 0, 1e6, false},      {"time", 0, 1e15, true}};
    int index = 2;
    for (const auto& part : parts) {
      double value = 0;
      if (ReadDouble(message, part.name, part.low, part.high, value)) list->SetDouble(index, value);
      else if (part.required) return;
      else list->SetNull(index);
      ++index;
    }
  } else if (*kind != "allowed" && *kind != "denied" && *kind != "unavailable") {
    return;
  }
  frame->SendProcessMessage(PID_RENDERER, answer);
}

// MARK: Dragging

bool PageClient::StartDragging(CefRefPtr<CefBrowser>, CefRefPtr<CefDragData> data, DragOperationsMask allowed, int,
                               int) {
  if (closing_ || !visible_ || assistant_url || dragged_ || files_inside_) return false;
  // Dropping a path grants the page access to that file. Only Plume's own drop may carry one.
  std::vector<CefString> files;
  if (data->GetFilePaths(files) && !files.empty()) return false;
  dragged_ = data->Clone();
  // Chromium refuses file contents that come back into a page.
  dragged_->ResetFileContents();
  drag_allowed_ = allowed;
  drag_operation_ = DRAG_OPERATION_NONE;
  drag_inside_ = false;
  drag_waiting_ = 0;
  drop_at_.reset();
  auto message = Message(message::kDrag);
  xpc_dictionary_set_string(message, "kind", "start");
  if (data->HasImage()) {
    for (const double scale : {scale_, 1.0}) {
      int width = 0, height = 0;
      const auto bitmap = data->GetImage()->GetAsBitmap(static_cast<float>(scale), CEF_COLOR_TYPE_BGRA_8888,
                                                        CEF_ALPHA_TYPE_PREMULTIPLIED, width, height);
      if (!bitmap || bitmap->GetSize() > message::kMaxDragBytes) continue;
      const auto spot = data->GetImageHotspot();
      xpc_dictionary_set_data(message, "pixels", bitmap->GetRawData(), bitmap->GetSize());
      xpc_dictionary_set_int64(message, "width", width);
      xpc_dictionary_set_int64(message, "height", height);
      xpc_dictionary_set_double(message, "scale", scale);
      xpc_dictionary_set_double(message, "x", spot.x);
      xpc_dictionary_set_double(message, "y", spot.y);
      break;
    }
  }
  Export(data, message);
  Engine::Shared().Send(message);
  // A quick flick can end before Chromium reports the drag. Finish it where the pointer stopped.
  if (!held_) {
    const CefRefPtr<PageClient> self(this);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self->dragged_ && !self->drop_at_ && !self->held_) self->DropDrag(self->pointer_);
    });
  }
  return true;
}

void PageClient::Export(CefRefPtr<CefDragData> data, xpc_object_t message) const {
  const auto add = [&](const char* key, const CefString& value, size_t limit) {
    const auto text = value.ToString();
    if (!text.empty() && text.size() <= limit) xpc_dictionary_set_string(message, key, text.c_str());
  };
  add("url", data->GetLinkURL(), message::kMaxAddressBytes);
  add("title", data->GetLinkTitle(), message::kMaxTitleBytes);
  add("text", data->GetFragmentText(), message::kMaxTextBytes);
  // Collects a picture's file in memory. Chromium writes it once, in order.
  class Bytes : public CefWriteHandler {
   public:
    size_t Write(const void* source, size_t size, size_t count) override {
      if (!size || count > (message::kMaxPictureBytes - data.size()) / size) return 0;
      const auto bytes = static_cast<const uint8_t*>(source);
      data.insert(data.end(), bytes, bytes + size * count);
      return count;
    }
    int Seek(int64_t, int) override { return -1; }
    int64_t Tell() override { return static_cast<int64_t>(data.size()); }
    int Flush() override { return 0; }
    bool MayBlock() override { return false; }
    std::vector<uint8_t> data;

   private:
    IMPLEMENT_REFCOUNTING(Bytes);
  };
  const size_t size = data->GetFileContents(nullptr);
  if (!size || size > message::kMaxPictureBytes) return;
  CefRefPtr<Bytes> file = new Bytes;
  file->data.reserve(size);
  if (data->GetFileContents(CefStreamWriter::CreateForHandler(file)) != size || file->data.size() != size) return;
  xpc_dictionary_set_data(message, "picture", file->data.data(), file->data.size());
  add("name", data->GetFileName(), 255);
}

void PageClient::UpdateDragCursor(CefRefPtr<CefBrowser>, DragOperation operation) {
  const bool changed = (operation == DRAG_OPERATION_NONE) != (drag_operation_ == DRAG_OPERATION_NONE);
  drag_operation_ = operation;
  if (drag_waiting_ > 0) --drag_waiting_;
  if (drop_at_ && !drag_waiting_) return EndDrag(*drop_at_, true);
  if (changed) SendDragAllowed(operation != DRAG_OPERATION_NONE);
}

void PageClient::SendDragAllowed(bool allowed) {
  auto message = Message(message::kDrag);
  xpc_dictionary_set_string(message, "kind", "allowed");
  xpc_dictionary_set_bool(message, "value", allowed);
  Engine::Shared().Send(message);
}

void PageClient::MoveDrag(const CefMouseEvent& event) {
  const auto host = browser_->GetHost();
  const bool inside = event.x >= 0 && event.y >= 0 && event.x < width_ && event.y < height_;
  if (inside && !drag_inside_) {
    host->DragTargetDragEnter(dragged_, event, drag_allowed_);
    ++drag_waiting_;
  }
  if (inside) {
    host->DragTargetDragOver(event, drag_allowed_);
    ++drag_waiting_;
  }
  if (!inside && drag_inside_) {
    host->DragTargetDragLeave();
    drag_waiting_ = 0;
    if (std::exchange(drag_operation_, DRAG_OPERATION_NONE) != DRAG_OPERATION_NONE) SendDragAllowed(false);
  }
  drag_inside_ = inside;
}

void PageClient::DropDrag(const CefMouseEvent& event) {
  MoveDrag(event);
  if (!drag_inside_ || !drag_waiting_) return EndDrag(event, true);
  drop_at_ = event;
  // A busy page must not hold the item for long.
  const CefRefPtr<PageClient> self(this);
  const auto item = dragged_;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
    if (self->drop_at_ && self->dragged_ == item) self->EndDrag(*self->drop_at_, true);
  });
}

void PageClient::EndDrag(const CefMouseEvent& event, bool drop, DragOperation outside) {
  drop_at_.reset();
  if (!std::exchange(dragged_, nullptr) || !browser_) return;
  const auto host = browser_->GetHost();
  const bool delivered = drop && drag_inside_ && drag_operation_ != DRAG_OPERATION_NONE;
  if (delivered) {
    NotePress(event);
    host->DragTargetDrop(event);
  }
  if (!delivered && drag_inside_) host->DragTargetDragLeave();
  drag_inside_ = false;
  host->DragSourceEndedAt(event.x, event.y, delivered ? drag_operation_ : outside);
  host->DragSourceSystemDragEnded();
  auto message = Message(message::kDrag);
  xpc_dictionary_set_string(message, "kind", "end");
  xpc_dictionary_set_bool(message, "value", delivered);
  Engine::Shared().Send(message);
}

std::optional<std::vector<CefString>> PageClient::StagedFiles(xpc_object_t list, size_t limit) const {
  if (!list || xpc_get_type(list) != XPC_TYPE_ARRAY || !xpc_array_get_count(list) ||
      xpc_array_get_count(list) > limit) return std::nullopt;
  std::vector<CefString> paths;
  for (size_t i = 0; i < xpc_array_get_count(list); ++i) {
    const auto file = StagingObject(xpc_array_get_value(list, i), false);
    if (!file || !IsSpaceIdentifier(file->parent_path().filename().string())) return std::nullopt;
    const auto root = file->parent_path().parent_path().filename().string();
    const auto prefix = "PlumeUpload-" + identifier_ + "-";
    if (!root.starts_with(prefix) || !IsSpaceIdentifier(root.substr(prefix.size()))) return std::nullopt;
    paths.emplace_back(file->string());
  }
  return paths;
}

void PageClient::DragFiles(xpc_object_t message) {
  const auto kind = ReadString(message, "kind", 16);
  const auto host = browser_->GetHost();
  constexpr auto copy = DRAG_OPERATION_COPY;
  constexpr auto link = static_cast<DragOperationsMask>(DRAG_OPERATION_COPY | DRAG_OPERATION_LINK);
  double x = 0, y = 0;
  int count = 0;
  if (!kind) return;
  if (*kind == "out") {  // The page's own item ended in another app, or nowhere.
    held_ = false;
    if (!drop_at_) {
      EndDrag(pointer_, false, xpc_dictionary_get_bool(message, "value") ? DRAG_OPERATION_COPY : DRAG_OPERATION_NONE);
    }
    return;
  }
  if (dragged_) return;
  if (*kind == "exit" || !visible_ || closing_ || assistant_url) {
    LeaveDrop();
    return;
  }
  if (!ReadDouble(message, "x", 0, message::kMaxViewPoints, x) ||
      !ReadDouble(message, "y", 0, message::kMaxViewPoints, y)) return;
  CefMouseEvent event;
  event.x = static_cast<int>(std::lround(x));
  event.y = static_cast<int>(std::lround(y));
  if (*kind == "enter") {
    // Pages learn only how many files or what kind of item is above them. These stand-ins hold nothing real.
    auto data = CefDragData::Create();
    if (ReadInt(message, "count", 1, 64, count)) {
      for (int i = 0; i < count; ++i) data->AddFile("/var/empty/PlumeDrop" + std::to_string(i), "");
    } else {
      if (xpc_dictionary_get_bool(message, "link")) data->SetLinkURL("https://plume.invalid/");
      else if (!xpc_dictionary_get_bool(message, "plain")) return;
      data->SetFragmentText(" ");
    }
    LeaveDrop();
    files_inside_ = true;
    inside_ = data;
    drag_operation_ = DRAG_OPERATION_NONE;
    inside_allowed_ = count ? copy : link;
    host->DragTargetDragEnter(data, event, inside_allowed_);
    host->DragTargetDragOver(event, inside_allowed_);
  } else if (*kind == "over" && files_inside_) {
    host->DragTargetDragOver(event, inside_allowed_);
  } else if (*kind == "drop" && files_inside_ && !drop_) {
    const auto files = xpc_dictionary_get_value(message, message::kFiles);
    Drop drop{event, browser_->GetMainFrame()->GetURL().ToString(), 0, {}, {}, {}, {}};
    if (ReadString(message, "url", message::kMaxAddressBytes) != drop.document) return LeaveDrop();
    if (files) {
      const auto paths = StagedFiles(files, 64);
      if (!paths) return LeaveDrop();
      drop.files = *paths;
    } else {
      drop.link = ReadString(message, "link", message::kMaxAddressBytes);
      drop.text = ReadString(message, "text", message::kMaxTextBytes);
      drop.title = ReadString(message, "title", message::kMaxTitleBytes);
      const auto parts = drop.link ? Parse(*drop.link) : std::nullopt;
      if (drop.link ? !parts || (parts->scheme != "https" && parts->scheme != "http") : !drop.text) return LeaveDrop();
    }
    drop_ = drop;
    if (OneSite()) return Deliver();
    // CEF doesn't say which frame gets a drop. Only the page itself may, never an embedded website in it.
    drop_->question = AskSpot(event);
  }
}

void PageClient::LeaveDrop() {
  drop_.reset();
  inside_ = nullptr;
  if (std::exchange(files_inside_, false)) browser_->GetHost()->DragTargetDragLeave();
}

void PageClient::Deliver() {
  if (!drop_ || !inside_ || !visible_ || closing_ || dragged_ ||
      browser_->GetMainFrame()->GetURL().ToString() != drop_->document) return LeaveDrop();
  // Chromium hands over what the item holds at the drop. Filling it only now keeps the page unaware until then. An item
  // that leaves and enters again would find a page such as an image search no longer ready for it.
  inside_->ClearFilenames();
  for (const auto& path : drop_->files) {
    inside_->AddFile(path, std::filesystem::path(path.ToString()).filename().string());
  }
  inside_->SetLinkURL(drop_->link.value_or(std::string()));
  inside_->SetLinkTitle(drop_->title.value_or(std::string()));
  inside_->SetFragmentText(drop_->text.value_or(std::string()));
  browser_->GetHost()->DragTargetDrop(drop_->event);
  files_inside_ = false;
  inside_ = nullptr;
  drop_.reset();
}

void PageClient::Key(xpc_object_t message) {
  auto kind = ReadString(message, "kind", 16);
  int code = 0;
  if (!kind || !ReadInt(message, "code", 0, 0xFFFF, code)) {
    return;
  }
  CefKeyEvent event;
  if (*kind == "rawdown") {
    pressed_at_ = std::chrono::steady_clock::now();
    event.type = KEYEVENT_RAWKEYDOWN;
  } else if (*kind == "down") {
    pressed_at_ = std::chrono::steady_clock::now();
    event.type = KEYEVENT_KEYDOWN;
  } else if (*kind == "up") {
    event.type = KEYEVENT_KEYUP;
  } else if (*kind == "char") {
    event.type = KEYEVENT_CHAR;
  } else {
    return;
  }
  if (dragged_ && code == 53) {  // Escape puts a dragged item back.
    if (*kind != "up") EndDrag(CefMouseEvent(), false);
    return;
  }
  event.native_key_code = code;
  event.modifiers = ReadModifiers(message);
  event.character = static_cast<char16_t>(xpc_dictionary_get_uint64(message, "character") & 0xFFFF);
  event.unmodified_character = static_cast<char16_t>(xpc_dictionary_get_uint64(message, "unmodified") & 0xFFFF);
  if (const int64_t id = xpc_dictionary_get_int64(message, "id"); id > 0 && *kind == "down") {
    if (shortcuts_.size() == 8) shortcuts_.pop_front();
    shortcuts_.emplace_back(id, code);
  }
  NoteTyping();
  browser_->GetHost()->SendKeyEvent(event);
}

void PageClient::SecretFocus(const std::string& frame, bool focused) {
  // Frames can live in different processes, so the old one's farewell may come after the new one's greeting.
  if (closing_ || (!focused && secret_frame_ != frame)) return;
  secret_frame_ = focused ? frame : std::string();
  auto event = Message(message::kSecret);
  xpc_dictionary_set_bool(event, "value", focused);
  Engine::Shared().Send(event);
}

void PageClient::OnFrameDestroyed(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame) {
  // The process of a removed frame ends without saying that its field lost the focus.
  if (!secret_frame_.empty()) SecretFocus(frame->GetIdentifier().ToString(), false);
}

bool PageClient::OnKeyEvent(CefRefPtr<CefBrowser>, const CefKeyEvent& event, CefEventHandle) {
  if (event.type != KEYEVENT_RAWKEYDOWN && event.type != KEYEVENT_KEYDOWN) return false;
  auto found = std::find_if(shortcuts_.begin(), shortcuts_.end(),
                            [&](const auto& item) { return item.second == event.native_key_code; });
  if (found == shortcuts_.end()) return false;
  xpc_object_t message = Message(message::kUnusedKey);
  xpc_dictionary_set_int64(message, "id", found->first);
  // Chromium answers in order, so the page used every earlier one.
  shortcuts_.erase(shortcuts_.begin(), found + 1);
  Engine::Shared().Send(message);
  return true;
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
  NoteTyping();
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
  NoteTyping();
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
  } else if (*command == "respell" || *command == "learn") {
    const auto word = ReadString(message, "word", 256);
    if (!word || word->empty()) return;
    if (*command == "respell") browser_->GetHost()->ReplaceMisspelling(*word);
    else browser_->GetHost()->AddWordToDictionary(*word);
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
  if (show) popup_at_ = std::chrono::steady_clock::now();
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
  std::optional<FrameChange> change;
  if (info.extra.has_capture_counter && info.extra.has_capture_update_rect) {
    const cef_rect_t& area = info.extra.capture_update_rect;
    change = FrameChange{{area.x, area.y, int64_t{area.x} + area.width, int64_t{area.y} + area.height},
                         info.extra.capture_counter};
  }
  const int slot = ring.Copy(surface, change, fresh);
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

// MARK: Assistive apps

void PageClient::OnScrollOffsetChanged(CefRefPtr<CefBrowser> browser, double x, double y) {
  if (closing_ || !outline_) return;
  xpc_object_t message = Message(message::kOutline);
  xpc_dictionary_set_double(message, "x", x);
  xpc_dictionary_set_double(message, "y", y);
  Engine::Shared().Send(message);
}

void PageClient::OnAccessibilityTreeChange(CefRefPtr<CefValue> value) {
  if (closing_ || !outline_ || assistant_url) return;
  SendOutline(value, [this](const std::string& text) {
    xpc_object_t message = Message(message::kOutline);
    xpc_dictionary_set_data(message, "change", text.data(), text.size());
    Engine::Shared().Send(message);
  });
}

void PageClient::OnAccessibilityLocationChange(CefRefPtr<CefValue> value) {
  if (closing_ || !outline_ || assistant_url) return;
  SendOutlineMoves(value, [this](const std::string& text) {
    xpc_object_t message = Message(message::kOutline);
    xpc_dictionary_set_data(message, "change", text.data(), text.size());
    Engine::Shared().Send(message);
  });
}

// MARK: Page state

void PageClient::OnLoadingStateChange(CefRefPtr<CefBrowser> browser, bool loading, bool back, bool forward) {
  load_in_progress_ = loading;
  xpc_object_t message = Message(message::kState);
  xpc_dictionary_set_bool(message, "loading", loading);
  xpc_dictionary_set_bool(message, "back", back);
  xpc_dictionary_set_bool(message, "forward", forward);
  if (!loading && std::any_of(downloads_.begin(), downloads_.end(), [](const auto& item) {
        return item.second.handoff != nullptr;
      })) {
    xpc_dictionary_set_bool(message, "downloadHandoff", true);
  }
  Engine::Shared().Send(message);
  if (!loading) {
    if (download_navigation_) {
      download_navigation_->expires =
          std::min(download_navigation_->expires, std::chrono::steady_clock::now() + std::chrono::seconds(5));
    }
    SendSecurity();
    FlushDownloadHandoffs();
    if (std::exchange(print_waiting_, false)) Engine::Shared().Send(Message(message::kPrint));
  }
}

void PageClient::OnLoadStart(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, TransitionType) {
  // Unlike address changes, this excludes history state and fragment changes in a live call.
  if (!frame->IsMain()) return;
  preview_committed_ = false;
  asked_to_print_ = print_waiting_ = playback_refused_ = false;
  secret_frame_.clear();
  InvalidatePreview();
  download_navigation_.reset();
  download_approval_.reset();
  CancelDownloadHandoffs();
  EndMicrophone();
  CancelQuestions();
  // The blank page behind a new tab can start after the requested server has already asked for a sign-in.
  const auto started = Parse(frame->GetURL());
  const auto opening = opening_.empty() ? std::nullopt : Parse(opening_);
  if (started && opening && started->origin == opening->origin) {
    CancelSignIn();
    opening_.clear();
  }
  // The old document can't answer any more. Until its clicks run out, treat them as an embedded website's.
  if (!std::exchange(presses_, {}).empty()) embedded_input_at_ = std::chrono::steady_clock::now();
  // Chromium reports the new address next. Script address changes never reach this callback.
  Engine::Shared().Send(Message("document"));
  ++capture_change_;
  if (!media_granted_) return;
  media_granted_ = false;
  Engine::Shared().Send(Message("callDocumentEnded"));
}

void PageClient::OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int status) {
  if (frame->IsMain()) {
    preview_committed_ = status >= 200 && status < 400;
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
  xpc_dictionary_set_int64(message, "revision", preview_revision_);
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
  if (code != kErrorAborted) preview_committed_ = false;
  if (url == opening_) {
    CancelSignIn();
    opening_.clear();
  }
  InvalidatePreview();
  if (code != kErrorAborted) {
    download_navigation_.reset();
    download_approval_.reset();
    CancelDownloadHandoffs();
  }
  xpc_object_t message = Message(message::kFailure);
  xpc_dictionary_set_int64(message, "code", code);
  xpc_dictionary_set_string(message, "url", Bounded(url, message::kMaxAddressBytes).c_str());
  if (code == kErrorEmptyAnswer) {
    // Chromium reports an HTTP answer without content this way. Plume needs to know which answer it was.
    auto entry = browser->GetHost()->GetVisibleNavigationEntry();
    // The page before it can still be the visible one, and its status says nothing about this address.
    if (entry && entry->IsValid() && entry->GetURL() == url) {
      xpc_dictionary_set_int64(message, "status", entry->GetHttpStatusCode());
    }
  }
  Engine::Shared().Send(message);
}

void PageClient::OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& url) {
  if (!frame->IsMain()) {
    return;
  }
  InvalidatePreview();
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
  xpc_dictionary_set_int64(message, "type", type == CT_CUSTOM ? CT_POINTER : type);
  // Plume checks the size again and keeps the arrow for an image it refuses.
  const int width = custom.size.width, height = custom.size.height;
  if (type == CT_CUSTOM && custom.buffer && width > 0 && height > 0 && width <= message::kMaxCursorPixels &&
      height <= message::kMaxCursorPixels) {
    xpc_dictionary_set_data(message, "pixels", custom.buffer, static_cast<size_t>(width) * height * 4);
    xpc_dictionary_set_int64(message, "width", width);
    xpc_dictionary_set_int64(message, "height", height);
    xpc_dictionary_set_int64(message, "x", custom.hotspot.x);
    xpc_dictionary_set_int64(message, "y", custom.hotspot.y);
    xpc_dictionary_set_double(message, "scale", custom.image_scale_factor);
  }
  Engine::Shared().Send(message);
  return true;
}

void PageClient::OnFullscreenModeChange(CefRefPtr<CefBrowser> browser, bool fullscreen) {
  // Chromium has checked for a click. Plume checks the page again and owns the window.
  if (fullscreen && (!visible_ || closing_)) {
    browser->GetHost()->ExitFullscreen(false);
    return;
  }
  xpc_object_t message = Message(message::kFullScreen);
  xpc_dictionary_set_bool(message, "value", fullscreen);
  Engine::Shared().Send(message);
}

// MARK: Lifetime

/// The number that Chromium's extension functions use for the page created just now, or 0 if that isn't certain.
///
/// CefBrowser::GetIdentifier counts separately, although its header says otherwise. Chromium numbers a page and calls
/// OnAfterCreated in one step on this thread, and keeps the last number in this preference.
static int NewTabNumber() {
  static int last = 0;
  auto preferences = CefPreferenceManager::GetGlobalPreferenceManager();
  auto value = preferences ? preferences->GetPreference("session_id_generator_last_value") : nullptr;
  if (!value || value->GetType() != VTYPE_STRING) return 0;
  const std::string text = value->GetString().ToString();
  int number = 0;
  const auto [end, error] = std::from_chars(text.data(), text.data() + text.size(), number);
  if (error != std::errc() || end != text.data() + text.size() || number <= 0 || number == last) return 0;
  last = number;
  return number;
}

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
  if (fits) browser->GetHost()->SetAutoResizeEnabled(true, CefSize(25, 25), CefSize(800, 600));
  const int tab = NewTabNumber();
  if (tab > 0 && extension.empty() && proxy_guard_ && !proxy_guard_->space.empty()) {
    auto message = Message(message::kTab);
    xpc_dictionary_set_int64(message, "id", tab);
    Engine::Shared().Send(message);
  }
  auto pending = std::move(pending_);
  pending_.clear();
  for (auto& [operation, message] : pending) {
    Receive(operation, message);
  }
}

bool PageClient::OnAutoResize(CefRefPtr<CefBrowser>, const CefSize& size) {
  if (!fits) return false;
  auto message = Message(message::kFit);
  xpc_dictionary_set_double(message, "width", size.width);
  xpc_dictionary_set_double(message, "height", size.height);
  Engine::Shared().Send(message);
  return true;
}

bool PageClient::JustUsed(int browser, const std::string& asking) const {
  return !closing_ && !asking.empty() && extension == asking && browser_ && browser_->GetIdentifier() == browser &&
         std::chrono::steady_clock::now() - pressed_at_ < std::chrono::seconds(5);
}

CefRefPtr<CefBrowser> PageClient::BrowserIn(const std::string& space) const {
  return !closing_ && proxy_guard_ && !space.empty() && proxy_guard_->space == space ? browser_ : nullptr;
}

CefRefPtr<CefResourceRequestHandler> PageClient::GetResourceRequestHandler(
    CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest> request, bool, bool,
    const CefString& request_initiator, bool&) {
  auto bridge = ExtensionRequest(request, proxy_guard_ ? proxy_guard_->space : std::string(), request_initiator);
  return bridge ? bridge : this;
}

void PageClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  EndMicrophone();
  if (lookup_) std::exchange(lookup_, nullptr)->Cancel();
  InvalidatePreview();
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
  preview_committed_ = false;
  InvalidatePreview();
  EndMicrophone();
  Engine::Shared().Send(Message(message::kCrashed));
}

// MARK: Plume's rules

bool PageClient::OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                CefRefPtr<CefRequest> request,
                                bool user_gesture,
                                bool is_redirect) {
  const CefString url = request->GetURL();
  if (assistant_url && (!frame->IsMain() || is_redirect || request->GetMethod() != "GET" ||
                        request->GetPostData() || (url != "about:blank" && url.ToString() != *assistant_url))) {
    return true;
  }
  if (frame->IsMain()) {
    InvalidatePreview();
    CancelQuestions();
    CancelSignIn();
    EndDrag(CefMouseEvent(), false);
    files_inside_ = false;
    inside_ = nullptr;
    drop_.reset();
    opening_.clear();
    // Browser-wide loading also covers child frames. Only a main navigation
    // invalidates the native device prompt, including a same-address reload.
    Engine::Shared().Send(Message("mainNavigation"));
    download_approval_.reset();
    CancelDownloadHandoffs();
    auto prior = std::exchange(download_navigation_, std::nullopt);
    const auto document = frame->GetURL().ToString();
    const auto focused = browser->GetFocusedFrame();
    const bool get = request->GetMethod() == "GET" && !request->GetPostData();
    const bool post = request->GetMethod() == "POST";
    if (visible_ && !closing_ && focused && focused->IsMain() && (get || post) && proxy_guard_ &&
        !ShouldCancelForProxy(url, *proxy_guard_) && DownloadAddress(url, document)) {
      if (is_redirect && prior && prior->Current() && prior->document == document) {
        prior->target = url.ToString();
        prior->generated = prior->generated || !get || prior->target.starts_with("blob:");
        download_navigation_ = std::move(prior);
      } else if (!is_redirect && user_gesture) {
        auto source = Parse(document);
        if (source && source->scheme == "https" && document.size() <= message::kMaxAddressBytes) {
          download_navigation_ = DownloadIntent{
              url.ToString(), url.ToString(), document, !get || url.ToString().starts_with("blob:")};
        }
      }
    }
  }
  if (url.ToString().size() > message::kMaxAddressBytes) return true;
  if (!extension.empty() && frame->IsMain()) {
    // Plume opens anything else as an ordinary tab, where its website rules apply.
    if (url == "about:blank" || url.ToString().starts_with("chrome-extension://" + extension + "/")) return false;
    Blocked(url.ToString(), "extension");
    return true;
  }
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
    if (blocked && context->GetContentSetting(url, {}, type) != CEF_CONTENT_SETTING_VALUE_BLOCK) {
      if (frame->IsMain()) download_navigation_.reset();
      return true;
    }
  }
  if (frame->IsMain() && scheme != "https" && scheme != "http" && url != "about:blank") {
    return true;
  }
  if (scheme == "https" || scheme == "about" || scheme == "blob") {
    if (frame->IsMain() && scheme == "https") {
      if (!is_redirect) sign_in_attempts_ = 0;
      opening_ = url.ToString();
    }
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
  if (!is_proxy && (scheme == "basic" || scheme == "digest")) {
    CefRefPtr<PageClient> self(this);
    const std::string origin = origin_url.ToString(), server = host.ToString();
    CefRefPtr<CefAuthCallback> reply = callback;
    dispatch_async(dispatch_get_main_queue(), ^{
      self->AskSignIn(origin, server, port, reply);
    });
    return true;
  }
  // Never supply proxy credentials to origin servers, and always cancel explicitly
  // so Chromium's windowless runtime never creates a Views modal login dialog.
  if (!is_proxy || !proxy_guard_ || !proxy_guard_->ready.load(std::memory_order_acquire) ||
      proxy_guard_->block_mode.load(std::memory_order_acquire) != ProxyGuard::kNormal || port < 1 || port > 65535) {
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
  ProxySecret credential;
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
  callback->Continue(credential.username, credential.password);
  return true;
}

#if defined(PLUME_FIXTURES)
namespace {

// Shows a digest of a fixed script, which the app compares with its own copy.
std::string RulesPage(const char* script) {
  return std::string("<title>Loading</title><script type=\"text/plain\">") + script +
      "</script><script>crypto.subtle.digest('SHA-256', new TextEncoder().encode("
      "document.querySelector('script').textContent.trim())).then(value => { document.title = 'Rules ' + "
      "Array.from(new Uint8Array(value), byte => byte.toString(16)).join(' '); });</script>";
}

// Answers with a length of zero. CEF's stream handler can't send an answer without content.
class EmptyAnswer final : public CefResourceHandler {
 public:
  explicit EmptyAnswer(int status) : status_(status) {}
  bool Open(CefRefPtr<CefRequest>, bool& handled, CefRefPtr<CefCallback>) override {
    handled = true;
    return true;
  }
  void GetResponseHeaders(CefRefPtr<CefResponse> response, int64_t& length, CefString&) override {
    response->SetStatus(status_);
    response->SetMimeType("text/html");
    length = 0;
  }
  bool Read(void*, int, int& count, CefRefPtr<CefResourceReadCallback>) override {
    count = 0;
    return false;
  }
  void Cancel() override {}

 private:
  const int status_;
  IMPLEMENT_REFCOUNTING(EmptyAnswer);
};

}  // namespace

// The UI runner cannot bind sockets. Serve only this reserved Debug loopback origin inside CEF.
CefRefPtr<CefResourceHandler> PageClient::GetResourceHandler(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>,
                                                            CefRefPtr<CefRequest> request) {
  auto url = request->GetURL().ToString();
  if (url == "https://plume-call.invalid/audio") {
    auto command = CefCommandLine::GetGlobalCommandLine();
    if (!command || !command->HasSwitch("use-fake-device-for-media-stream")) {
      // Verify the same feature detection a pre-join page uses without starting a stream.
      static char unavailable[] = R"HTML(<title>Checking media controls</title><script>
        const embedded = ['HTMLUserMediaElement', 'HTMLCameraElement', 'HTMLMicrophoneElement'];
        document.title = embedded.some(name => name in window) ? 'Unsupported media control exposed'
            : typeof navigator.mediaDevices?.getUserMedia === 'function' ? 'No simulated devices' : 'Missing media API';
      </script>)HTML";
      return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(unavailable, sizeof(unavailable) - 1));
    }
    // Chromium drops input until a page has drawn once, so it says that it is ready only then.
    static char audio[] = R"HTML(<title>Loading</title><script>
      requestAnimationFrame(() => requestAnimationFrame(() => { document.title = 'Ready'; }));
      document.onclick = async () => {
        try {
          const stream = await navigator.mediaDevices.getUserMedia({audio:true,video:false});
          document.title = 'Track acquired';
          const devices = await navigator.mediaDevices.enumerateDevices();
          const mic = devices.some(d => d.kind === 'audioinput' && d.label.length > 0);
          const track = stream.getAudioTracks()[0];
          document.title = track?.readyState === 'live' && !stream.getVideoTracks().length
              ? (mic ? 'Audio ready' : 'No input label') : 'Missing track';
          stream.getTracks().forEach(track => track.stop());
        } catch (error) { document.title = error.name; }
      };
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(audio, sizeof(audio) - 1));
  }
  if (url == "https://www.example.com/place") {
    // Asks as soon as it opens, first from a frame, then once, then with a watch that a click ends.
    static char place[] = R"HTML(<title>Asking</title><script>
      const early = !String(navigator.geolocation.getCurrentPosition).includes('native code');
      const once = (where, options) => new Promise((done, fail) =>
          where.navigator.geolocation.getCurrentPosition(done, fail, options));
      const state = async () => (await navigator.permissions.query({name: 'geolocation'})).state;
      const changes = [];
      addEventListener('load', async () => {
        const status = await navigator.permissions.query({name: 'geolocation'});
        status.onchange = () => changes.push(status.state);
        const before = await state(), button = 'HTMLGeolocationElement' in window;
        const inner = await once(document.querySelector('iframe').contentWindow).then(() => 'open', error => error.code);
        try {
          const place = await once(window, {timeout: 60000, maximumAge: 0}), {coords} = place;
          const real = place instanceof GeolocationPosition && coords instanceof GeolocationCoordinates;
          const copy = JSON.parse(JSON.stringify(place)).coords.latitude === coords.latitude;
          document.title = ['Place', early, button, inner, before, await state(), coords.latitude, coords.longitude,
              coords.accuracy, coords.altitude, coords.heading, real, copy].join(' ');
          let count = 0;
          const watch = navigator.geolocation.watchPosition(place => {
            document.title = `Watch ${++count} ${place.coords.latitude}`;
            // The Mac isn't moving, so this has to be answered without another reading.
            if (count === 1) once(window).then(place => { document.title = `Again ${place.coords.latitude}`; });
          }, error => { document.title = `Ended ${error.code} ${error instanceof GeolocationPositionError} ${changes}`; },
              {enableHighAccuracy: true});
          onclick = () => { navigator.geolocation.clearWatch(watch); document.title = 'Cleared'; };
        } catch (error) { document.title = `Refused ${error.code} ${error.PERMISSION_DENIED}`; }
      });
    </script><iframe srcdoc="Inside"></iframe>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(place, sizeof(place) - 1));
  }
  if (url == "https://plume-call.invalid/devices") {
    // Reads each device's status after its test stream stopped, then changes devices as meeting sites do. The first
    // microphone of a session takes about 120 ms to start, so the camera stops halfway. Each later round stops the
    // old device at a different moment.
    static char devices[] = R"HTML(<title>Loading</title><script>
      const media = navigator.mediaDevices, wait = time => new Promise(done => setTimeout(done, time));
      const state = async name => (await navigator.permissions.query({name})).state;
      const stop = stream => stream.getTracks().forEach(track => track.stop());
      document.onclick = async () => {
        document.onclick = null;
        try {
          const before = [await state('microphone'), await state('camera')];
          stop(await media.getUserMedia({video: true}));
          await wait(300);
          const between = [await state('microphone'), await state('camera')];
          let current = await media.getUserMedia({video: true});
          const kind = current.getVideoTracks()[0]?.readyState;
          for (let round = 1; round <= 40; round++) {
            const next = media.getUserMedia(round % 2 ? {audio: true} : {video: true}), old = current;
            setTimeout(() => stop(old), round === 1 ? 60 : round * 2);
            current = await next;
            await wait(round * 2 + 10);
            if (current.getTracks()[0].readyState !== 'live') throw new Error('Ended in round ' + round);
          }
          const after = [await state('microphone'), await state('camera')];
          stop(current);
          document.title = ['Devices', ...before, ...between, kind, ...after].join(' ');
        } catch (error) { document.title = `Stopped ${error.name} ${error.message}`; }
      };
      requestAnimationFrame(() => requestAnimationFrame(() => { document.title = 'Ready'; }));
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(devices, sizeof(devices) - 1));
  }
  if (url == "https://plume-call.invalid/outside") {
    const std::string page = "<title>Outside " + std::to_string(ExtensionRequestsOutsideSpaces()) + "</title>";
    return new CefStreamResourceHandler(
        "text/html", CefStreamReader::CreateForData(const_cast<char*>(page.data()), page.size()));
  }
  if (url == "https://plume-call.invalid/visibility") {
    static char visibility[] = R"HTML(<title>visible</title><script>
      document.onvisibilitychange = () => { document.title = document.visibilityState; };
    </script>)HTML";
    return new CefStreamResourceHandler("text/html",
                                        CefStreamReader::CreateForData(visibility, sizeof(visibility) - 1));
  }
  if (url == "https://plume-call.invalid/fullscreen") {
    static char gallery[] = R"HTML(<title>Waiting</title><meta name="color-scheme" content="light dark">
    <style>body{font:20px system-ui;margin:0}main{height:60vh;display:grid;place-content:center;color:white;
    background:linear-gradient(120deg,#112230,#145757)}</style><main>Herons at dusk</main><script>
      const panel = document.querySelector('main');
      document.onkeydown = event => event.preventDefault();
      document.onfullscreenchange = () => {
        document.title = document.fullscreenElement ? 'Expanded' : 'Returned';
      };
      // The refusal arrives before the page can take a click.
      panel.requestFullscreen().catch(() => requestAnimationFrame(() => requestAnimationFrame(() => {
        document.title = 'Refused without a click';
      })));
      document.onclick = () => panel.requestFullscreen();
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(gallery, sizeof(gallery) - 1));
  }
  if (url == "https://plume-call.invalid/unsent") {
    static char draft[] = R"HTML(<title>Loading</title><meta name="color-scheme" content="light dark">
    <style>body{font:20px system-ui;margin:3em}</style><p>A draft that was never sent</p><script>
      document.onclick = () => { document.title = 'Unsent draft'; };
      window.onbeforeunload = event => event.preventDefault();
      // A title in the markup appears before the page can take a click.
      requestAnimationFrame(() => requestAnimationFrame(() => { document.title = 'Untouched'; }));
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(draft, sizeof(draft) - 1));
  }
  if (url == "https://plume-call.invalid/blank-frames") {
    // Keeps adding frames, which have no address until their first commit, while the page counts its input.
    static char frames[] = R"HTML(<title>Loading</title>
    <style>iframe { position: fixed; left: 400px; top: 300px; width: 50px; height: 50px }</style><body><script>
      let presses = 0, keys = 0;
      const show = () => { document.title = `Presses ${presses}, keys ${keys}`; };
      document.addEventListener('mousedown', () => { presses += 1; show(); });
      document.addEventListener('keydown', () => { keys += 1; show(); });
      setInterval(() => {
        const frame = document.createElement('iframe');
        frame.srcdoc = '<p>Added</p>';
        document.body.append(frame);
        const all = document.querySelectorAll('iframe');
        if (all.length > 8) all[0].remove();
      }, 5);
      // Chromium drops input until a page has drawn once, so tell the test only then.
      requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(show)));
    </script></body>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(frames, sizeof(frames) - 1));
  }
  if (url == "https://plume-call.invalid/reading") {
    // What an assistive app should find, with one button far below the visible page and one inside a frame.
    static char reading[] = R"HTML(<html lang="en"><title>Loading</title><meta name="color-scheme"
    content="light dark"><style>
      body { font: 20px system-ui; margin: 0 } button { position: absolute; left: 40px; width: 200px; height: 40px }
      input { display: block; font: inherit } button:disabled { color: CanvasText; background: Canvas }
    </style><nav aria-label="Trips"><a href="#herons">Heron walks</a></nav><h2>Morning ferry</h2>
    <p>Leaves at nine</p><label>Name on the ticket<input id="name" value="Ada"></label>
    <button style="top:300px" onclick="document.title = 'Pressed near'">Book</button>
    <button style="top:3000px" onclick="document.title = 'Pressed far'">Return</button>
    <button style="top:360px" disabled>Sold out</button>
    <iframe title="Map" srcdoc="<p>Harbour map</p>" style="position:absolute;top:420px;left:300px"></iframe><script>
      requestAnimationFrame(() => requestAnimationFrame(() => { document.title = 'Readable'; }));
    </script></html>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(reading, sizeof(reading) - 1));
  }
  if (url == "https://plume-call.invalid/embedded-login") {
    // A sign-in frame that takes the keyboard and later leaves, as many websites do after signing in.
    static char embedded[] = R"HTML(<title>Loading</title><body></body><script>
      const frame = document.createElement('iframe');
      frame.src = 'https://plume-tracker.invalid/login-frame';
      onmessage = () => {
        document.title = 'Ready';
        setTimeout(() => { frame.remove(); document.title = 'Signed in'; }, 2000);
      };
      document.body.append(frame);
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(embedded, sizeof(embedded) - 1));
  }
  if (url == "https://plume-tracker.invalid/login-frame") {
    static char field[] = R"HTML(<input type="password"><script>
      onload = () => { document.querySelector('input').focus(); parent.postMessage('ready', '*'); };
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(field, sizeof(field) - 1));
  }
  if (url == "https://plume-call.invalid/keys") {
    // Uses one shortcut, as a meeting site does to mute, and leaves the others to the browser.
    static char keys[] = R"HTML(<title>Loading</title><style>body { background: #f00 }</style><script>
      let seen = '';
      onkeydown = event => {
        if (!event.metaKey || event.key === 'Meta') return;
        if (event.key === 'd') event.preventDefault();
        seen += event.key;
        document.title = 'Seen ' + seen;
      };
      requestAnimationFrame(() => requestAnimationFrame(() => { document.title = 'Keys'; }));
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(keys, sizeof(keys) - 1));
  }
  if (url == "https://www.example.com/stalled") {
    // Another site that commits and then can't draw for a while.
    static char stalled[] = R"HTML(<title>Stalled</title><script>
      const end = performance.now() + 3000;
      while (performance.now() < end) {}
    </script><style>body { background: #00f }</style>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(stalled, sizeof(stalled) - 1));
  }
  if (url == "https://plume-call.invalid/squares") {
    // Changes one square per frame, so a surface that misses any change keeps a white square.
    static char squares[] = R"HTML(<title>Loading</title><style>
      body { margin: 0; background: white; } b { position: absolute; width: 40px; height: 40px; }
    </style><script>
      const colors = ['#f00', '#0f0', '#00f'];
      function start() {
        for (let i = 0; i < 48; i++) {
          const square = document.createElement('b');
          square.style.left = i % 8 * 80 + 20 + 'px'; square.style.top = Math.floor(i / 8) * 80 + 20 + 'px';
          document.body.append(square);
        }
        let next = 0;
        requestAnimationFrame(function step() {
          if (next === 48) return requestAnimationFrame(() => { document.title = 'Painted'; });
          document.body.children[next * 5 % 48].style.background = colors[next * 5 % 48 % 3];
          next += 1;
          requestAnimationFrame(step);
        });
      }
    </script><body onload="start()">)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(squares, sizeof(squares) - 1));
  }
  if (url == "https://plume-call.invalid/picture") {
    // One picture inside the page and one made by a script, each 3 by 2 pixels and shown much larger.
    static char picture[] = R"HTML(<title>Loading</title><style>
      body { margin: 0; } img { position: absolute; left: 20px; width: 90px; height: 60px; }
    </style><img id="own" style="top: 20px"><img id="made" style="top: 120px"><script>
      const canvas = document.createElement('canvas');
      canvas.width = 3; canvas.height = 2;
      const pen = canvas.getContext('2d');
      pen.fillStyle = '#f00'; pen.fillRect(0, 0, 3, 2);
      own.src = canvas.toDataURL();
      pen.fillStyle = '#00f'; pen.fillRect(0, 0, 3, 2);
      canvas.toBlob(async blob => {
        made.src = URL.createObjectURL(blob);
        await Promise.all([own.decode(), made.decode()]);
        document.title = 'Pictures';
      });
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(picture, sizeof(picture) - 1));
  }
  if (url == "https://plume-call.invalid/switches") {
    auto command = CefCommandLine::GetGlobalCommandLine();
    const std::string off = "," + (command ? command->GetSwitchValue("disable-features").ToString() : "") + ",";
    static std::string answer;
    answer = "<title>Off:";
    for (const char* name : {"GlicActorUi", "LensOverlay", "OptimizationHints", "KillOnInvalidNavigationHeaders"}) {
      if (off.find("," + std::string(name) + ",") != std::string::npos) answer += std::string(" ") + name;
    }
    answer += "</title>";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(answer.data(), answer.size()));
  }
  if (url == "https://plume-call.invalid/pace") {
    static char pace[] = R"HTML(<title>Measuring</title><p>Pace</p><script>
      function measure(label) {
        let frames = 0, start = 0;
        requestAnimationFrame(function step(now) {
          if (!start) start = now + 500;
          if (now >= start) frames += 1;
          if (now < start + 1000) return requestAnimationFrame(step);
          document.title = label + ' ' + Math.round((frames - 1) * 1000 / (now - start));
        });
      }
      measure(navigator.languages.join());
      document.onclick = () => measure('Again');
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(pace, sizeof(pace) - 1));
  }
  if (url == "https://plume-call.invalid/print") {
    static char ticket[] = R"HTML(<title>Loading</title><style>body{font:20px system-ui}p{break-after:page}</style>
      <p>Heron 1</p><p>Heron 2</p><p style="break-after:auto">Heron 3</p>
      <script>let count = 0;
      onclick = () => { print(); print(); document.title = `Asked ${++count} ${typeof print} ${print.name}`; };
      requestAnimationFrame(() => requestAnimationFrame(() => { document.title = 'Ticket'; }));
      </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(ticket, sizeof(ticket) - 1));
  }
  // Asks for copy protection, for Clear Key, or for the first inside a frame, as soon as the document starts.
  if (url == "https://plume-call.invalid/playback" || url == "https://plume-call.invalid/playback-open") {
    static char player[] = R"HTML(<title>Loading</title><meta name="color-scheme" content="light dark"><style>
      body{font:20px system-ui;margin:0}main{height:100vh;display:grid;place-content:center;color:white;
      background:linear-gradient(120deg,#3b1d4a,#0e7490)}</style><main>Tidal pools, episode 3</main><script>
      const {name} = navigator.requestMediaKeySystemAccess;
      const system = location.pathname.endsWith('open') ? 'org.w3.clearkey' : 'com.widevine.alpha';
      const wanted = [{videoCapabilities: [{contentType: 'video/webm; codecs="vp9"'}]}];
      const report = text => requestAnimationFrame(() => requestAnimationFrame(() => {
        document.title = text;
        if (parent !== window) parent.postMessage(text, '*');
      }));
      navigator.requestMediaKeySystemAccess(system, wanted)
        .then(access => `Allowed ${access.keySystem} ${name}`, error => `Refused ${error.name} ${name}`).then(report);
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(player, sizeof(player) - 1));
  }
  if (url == "https://plume-call.invalid/playback-frame") {
    static char outer[] = R"HTML(<title>Loading</title><script>
      onmessage = event => { document.title = `Framed ${event.data}`; };
      </script><iframe src="/playback" allow="encrypted-media"></iframe>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(outer, sizeof(outer) - 1));
  }
  if (url == "https://plume-call.invalid/login") {
    static char login[] = R"HTML(<title>Loading</title><meta name="color-scheme" content="light dark">
      <style>html{min-height:100%;background:repeating-linear-gradient(115deg,#0e7490 0 70px,#f59e0b 70px 130px,#fbeed3 130px 210px,#7c2d5b 210px 270px)}h1{width:max-content;padding:4px 12px;background:Canvas}body{font:16px system-ui;margin:40px}form{display:grid;gap:14px;width:300px}input,button{font:inherit;padding:8px}
      </style><h1>Field station</h1><main></main><script>
      const area = document.querySelector('main');
      function open(focus) {
        area.innerHTML = `<form><input name="search" type="search" placeholder="Search"><input name="user"
          autocomplete="username" placeholder="Name"><input name="pass" type="password" placeholder="Password">
          <button>Sign in</button></form>`;
        const form = area.firstChild;
        form.oninput = () => { document.title = `Filled ${form.user.value} ${form.pass.value.length}`; };
        form.onsubmit = event => {
          event.preventDefault();
          area.innerHTML = '<button>Sign out</button>';
          area.firstChild.onclick = () => { open(false); document.title = 'Ready'; };
          document.title = 'Signed in';
        };
        if (focus) form.pass.focus();
      }
      requestAnimationFrame(() => requestAnimationFrame(() => { open(true); document.title = 'Ready'; }));
      </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(login, sizeof(login) - 1));
  }
  if (url == "https://plume-call.invalid/login-rules") {
    const std::string page = RulesPage(kLoginScript);
    return new CefStreamResourceHandler(
        "text/html", CefStreamReader::CreateForData(const_cast<char*>(page.data()), page.size()));
  }
  if (url == "https://plume-call.invalid/passkey-rules") {
    const std::string page = RulesPage(kPasskeyScript);
    return new CefStreamResourceHandler(
        "text/html", CefStreamReader::CreateForData(const_cast<char*>(page.data()), page.size()));
  }
  if (url == "https://plume-call.invalid/location-rules") {
    const std::string page = RulesPage(kLocationScript);
    return new CefStreamResourceHandler(
        "text/html", CefStreamReader::CreateForData(const_cast<char*>(page.data()), page.size()));
  }
  if (url == "https://plume-call.invalid/pull-rules") {
    const std::string page = RulesPage(kPullScript);
    return new CefStreamResourceHandler(
        "text/html", CefStreamReader::CreateForData(const_cast<char*>(page.data()), page.size()));
  }
  if (url == "https://plume-call.invalid/passkey") {
    static char passkey[] = R"HTML(<title>Loading</title>
      <script>const early = !String(navigator.credentials.create).includes('native code');</script>
      <meta name="color-scheme" content="light dark"><style>body{font:16px system-ui;margin:40px}button,input{font:inherit;padding:8px;width:220px;display:block;
      margin-bottom:14px}</style><button id="make">Make</button><button id="use">Use</button>
      <input autocomplete="username webauthn" placeholder="Name"><script>
      const random = () => crypto.getRandomValues(new Uint8Array(32));
      let saved, waiting = new AbortController();
      async function check(answer, challenge) {
        const client = JSON.parse(new TextDecoder().decode(answer.response.clientDataJSON));
        const sent = btoa(String.fromCharCode(...challenge)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
        if (client.challenge !== sent || client.origin !== location.origin || client.type !== 'webauthn.get') return false;
        const signed = new Uint8Array([...new Uint8Array(answer.response.authenticatorData),
          ...new Uint8Array(await crypto.subtle.digest('SHA-256', answer.response.clientDataJSON))]);
        // Web Crypto wants the two numbers side by side, not DER.
        const der = new Uint8Array(answer.response.signature), parts = [];
        for (let at = 2; at < der.length; at += 2 + der[at + 1]) {
          const number = [...der.slice(at + 2, at + 2 + der[at + 1])];
          while (number.length > 32) number.shift();
          while (number.length < 32) number.unshift(0);
          parts.push(...number);
        }
        const key = await crypto.subtle.importKey('spki', saved.response.getPublicKey(),
          {name: 'ECDSA', namedCurve: 'P-256'}, false, ['verify']);
        return answer instanceof PublicKeyCredential &&
          crypto.subtle.verify({name: 'ECDSA', hash: 'SHA-256'}, key, new Uint8Array(parts), signed);
      }
      async function use(options) {
        const challenge = random();
        const answer = await navigator.credentials.get({publicKey: {challenge}, ...options});
        document.title = await check(answer, challenge) ? (options.mediation ? 'Picked' : 'Verified') : 'Wrong';
      }
      const fail = error => { if (error.name !== 'AbortError') document.title = error.name; };
      document.querySelector('#make').onclick = () => navigator.credentials.create({publicKey: {
        challenge: random(), rp: {name: 'Field station'}, user: {id: new Uint8Array([1, 2]), name: 'robin', displayName: ''},
        pubKeyCredParams: [{type: 'public-key', alg: -7}],
        excludeCredentials: saved ? [{type: 'public-key', id: saved.rawId}] : []
      }}).then(value => {
        saved = value; document.title = 'Created';
        use({mediation: 'conditional', signal: waiting.signal}).catch(fail);
      }).catch(fail);
      document.querySelector('#use').onclick = () => { waiting.abort(); use({}).catch(fail); };
      requestAnimationFrame(() => requestAnimationFrame(async () => {
        document.title = early && await PublicKeyCredential.isConditionalMediationAvailable() ? 'Ready' : 'Missing';
      }));
      </script>)HTML";
    return new CefStreamResourceHandler(
        "text/html", CefStreamReader::CreateForData(passkey, sizeof(passkey) - 1));
  }
  if (url == "https://plume-call.invalid/spelling") {
    static char note[] = R"HTML(<title>Loading</title><meta name="color-scheme" content="light dark">
      <style>body{font:28px system-ui;margin:20px}</style><p contenteditable lang="en"></p><script>
      const note = document.querySelector('p');
      note.oninput = () => { document.title = note.textContent; };
      // Chromium may skip spelling in a field that a script focused, so a click has to give it the keyboard.
      note.onfocus = () => { if (!note.textContent) document.title = 'Focused'; };
      document.onkeydown = event => { if (event.key === 'PageDown') document.title = 'Heard'; };
      requestAnimationFrame(() => requestAnimationFrame(() => { document.title = 'Ready'; }));
      </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(note, sizeof(note) - 1));
  }
  if (url == "https://plume-call.invalid/drag" || url == "https://plume-call.invalid/drag-frame") {
    static char board[] = R"HTML(<title>Loading</title><meta name="color-scheme" content="light dark">
    <style>body{font:20px system-ui;margin:0}#card,#tray{position:absolute;left:20px;width:240px;box-sizing:border-box;
    padding:20px;border-radius:12px}#card{top:20px;height:80px;background:#1c6b6b;color:white}
    #tray{top:180px;height:180px;border:2px dashed gray}</style>
    <div id="card" draggable="true">Heron</div><div id="tray">Drop here</div><script>
      const card = document.querySelector('#card'), tray = document.querySelector('#tray');
      card.ondragstart = event => event.dataTransfer.setData('text/plain', 'heron');
      card.ondragend = event => { if (event.dataTransfer.dropEffect === 'none') document.title = 'Returned'; };
      tray.ondragover = event => { event.preventDefault(); document.title = 'Over ' + event.dataTransfer.items.length; };
      tray.ondrop = async event => {
        event.preventDefault();
        const files = [...event.dataTransfer.files];
        const text = event.dataTransfer.getData('text/plain');
        const parts = await Promise.all(files.map(async file => file.name + '=' + await file.text()));
        document.title = files.length ? 'Received ' + parts.join(',') : 'Dropped ' + text;
      };
      // Wait until the card has been drawn, so a press can find it.
      requestAnimationFrame(() => requestAnimationFrame(() => { document.title = 'Ready'; }));
    </script>)HTML";
    // An embedded website beside the tray, as many sites have.
    static std::string framed = std::string(board) + R"HTML(<iframe src="https://www.example.com/place"
        style="position:absolute;left:300px;top:180px;width:240px;height:180px;border:0"></iframe>)HTML";
    if (url.ends_with("-frame")) {
      return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(framed.data(), framed.size()));
    }
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(board, sizeof(board) - 1));
  }
  if (url.starts_with("https://plume-call.invalid/upload-frame?")) {
    // The page's own button is at the top, and an embedded website below it. The title counts both sides' file
    // questions that came back empty.
    static char page[] = R"HTML(<title>Loading</title><meta name="color-scheme" content="light dark">
    <style>body{margin:0}button,iframe{position:absolute;left:20px;width:240px;height:60px;top:10px;border:0}
    iframe{top:180px;height:180px}</style><button>Choose a file</button><script>
      const options = new URLSearchParams(location.search), mode = options.get('mode');
      const frame = document.createElement('iframe'), count = {own: 0, embedded: 0};
      const show = () => { document.title = `Ready ${count.own} ${count.embedded}`; };
      document.querySelector('button').onclick = () => {
        const input = document.createElement('input');
        input.type = 'file';
        input.oncancel = () => { ++count.own; show(); };
        input.click();
      };
      if (mode === 'cover') frame.style.cssText = 'top:0;opacity:0';
      frame.src = `https://${options.get('site')}/upload-embedded?mode=${mode}`;
      onmessage = event => {
        if (event.data === 'refused') ++count.embedded;
        if (event.data === 'shrink') frame.style.height = '1px';
        show();
      };
      if (mode === 'closed-decoy') {
        // A frame of the page's own with another frame inside must not stand in for the hidden one.
        const decoy = document.createElement('iframe');
        decoy.srcdoc = '<iframe src="https://www.example.com/place"></iframe>';
        decoy.style.cssText = 'left:300px;top:300px';
        document.body.append(decoy);
      }
      if (mode.startsWith('closed')) {
        // Scripts can't look inside, so only the wrapper around the embedded website can be found.
        const wrapper = document.createElement('div');
        wrapper.attachShadow({mode: 'closed'}).append(frame);
        frame.style.cssText = 'position:absolute;left:20px;top:180px;width:240px;height:180px;border:0';
        const outer = document.createElement('div');
        if (mode === 'closed-open') outer.attachShadow({mode: 'open'}).append(wrapper);
        document.body.append(mode === 'closed-open' ? outer : wrapper);
      } else {
        document.body.append(frame);
      }
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(page, sizeof(page) - 1));
  }
  if (url.starts_with("https://www.example.com/upload-embedded?") ||
      url.starts_with("https://ads.plume-call.invalid/upload-embedded?")) {
    // Tries to open a file question again and again, however it gets the person's input.
    static char embedded[] = R"HTML(<body style="margin:0;height:180px;background:#875"><script>
      const mode = new URLSearchParams(location.search).get('mode'), tell = text => parent.postMessage(text, '*');
      const ask = () => {
        const input = document.createElement('input');
        input.type = 'file';
        input.oncancel = () => tell('refused');
        input.click();
      };
      const insist = () => { ask(); const timer = setInterval(ask, 150); setTimeout(() => clearInterval(timer), 9000); };
      const freeze = time => { const end = performance.now() + time; while (performance.now() < end); };
      onmousedown = event => {
        event.preventDefault();  // The page keeps the keyboard focus, so only the click itself tells.
        if (mode === 'shrink') tell('shrink');
        if (mode === 'steal') focus(); else insist();
      };
      onkeydown = () => { parent.focus(); insist(); };
      // Chromium drops a click on a website that hasn't been drawn yet.
      requestAnimationFrame(() => requestAnimationFrame(() => tell('ready')));
      if (mode === 'freeze') setTimeout(() => freeze(8000), 300);
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(embedded, sizeof(embedded) - 1));
  }
  if (url == "https://plume-call.invalid/priority") {
    // Wait until no request is being handled, then report the engine's own scheduling priority.
    static char priority[] = R"HTML(<title>Measuring</title><script>
      setTimeout(async () => {
        document.title = `Priority ${await (await fetch('/priority/value')).text()}`;
      }, 2500);
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(priority, sizeof(priority) - 1));
  }
  if (url == "https://plume-call.invalid/priority/value") {
    proc_taskinfo info{};
    proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, sizeof info);
    auto value = std::to_string(info.pti_priority);
    return new CefStreamResourceHandler("text/plain", CefStreamReader::CreateForData(value.data(), value.size()));
  }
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
        if (typeof RTCPeerConnection === 'undefined' && typeof webkitRTCPeerConnection === 'undefined') {
          document.title = 'Peers disabled';
          return;
        }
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
  if (url == "https://www.example.com/cookies") {
    // A page on one site embeds a frame from its own site and one from another site. Each frame tries to
    // keep a cookie through script, and the title reports what each could read back.
    static char page[] = R"HTML(<title>Checking cookies</title>
      <iframe src="https://shop.example.com/cookie-frame"></iframe>
      <iframe src="https://plume-tracker.invalid/cookie-frame"></iframe>
      <script>
        const seen = {};
        addEventListener('message', event => {
          seen[new URL(event.origin).hostname] = event.data;
          if (Object.keys(seen).length === 2)
            document.title = `same ${seen['shop.example.com']}, cross ${seen['plume-tracker.invalid']}`;
        });
      </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(page, sizeof(page) - 1));
  }
  if (url == "https://shop.example.com/cookie-frame" || url == "https://plume-tracker.invalid/cookie-frame") {
    static char frame[] = R"HTML(<script>
      document.cookie = 'probe=1; SameSite=None; Secure; Path=/';
      parent.postMessage(document.cookie.includes('probe=1') ? 'kept' : 'blocked', '*');
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(frame, sizeof(frame) - 1));
  }
  if (url == "https://www.example.com/return") {
    // Reports whether an earlier visit left its cookie, then keeps one the way a sign-in does.
    static char visit[] = R"HTML(<title>Checking</title><script>
      const known = document.cookie.includes('garden=fern');
      document.cookie = 'garden=fern; Max-Age=86400; SameSite=Lax; Secure; Path=/';
      document.title = !document.cookie.includes('garden=fern') ? 'Cookie refused' : known ? 'Returned' : 'First visit';
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(visit, sizeof(visit) - 1));
  }
  if (url == "https://www.example.com/storage" || url == "https://shop.example.com/storage") {
    // Names what an earlier visit left behind, then leaves one of each kind.
    static char storage[] = R"HTML(<title>Checking</title><script>
      (async () => {
        const found = [];
        if (localStorage.getItem('garden')) found.push('local');
        if (await caches.has('garden')) found.push('cache');
        if ((await indexedDB.databases()).length) found.push('database');
        if (document.cookie.includes('garden=')) found.push('cookie');
        if (document.cookie.includes('orchard=')) found.push('shared');
        localStorage.setItem('garden', 'fern');
        await caches.open('garden');
        await new Promise(done => {
          const open = indexedDB.open('garden');
          open.onsuccess = () => { open.result.close(); done(); };
        });
        document.cookie = 'garden=fern; Max-Age=86400; SameSite=Lax; Secure; Path=/';
        document.cookie = 'orchard=pear; Domain=example.com; Max-Age=86400; SameSite=Lax; Secure; Path=/';
        document.title = 'Found ' + (found.join(' ') || 'nothing');
      })();
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(storage, sizeof(storage) - 1));
  }
  if (url == "https://www.example.com/missing") {
    return new EmptyAnswer(404);
  }
  if (url == "https://www.example.com/broken") {
    return new EmptyAnswer(500);
  }
  if (url == "https://www.example.com/lost") {
    // The website explains the missing page itself.
    static char lost[] = "<title>Our own page</title><h1>Nothing here</h1>";
    return new CefStreamResourceHandler(
        404, "Not Found", "text/html", {}, CefStreamReader::CreateForData(lost, sizeof(lost) - 1));
  }
  if (url == "https://www.example.com/filters") {
    // An extension prepares its rules after launch, so the page asks again until a request is stopped.
    // The second script must load, or an unreachable fixture would look like a working filter.
    static char filters[] = R"HTML(<title>Checking filters</title><script>
      const load = address => new Promise(done => {
        const script = document.createElement('script');
        script.src = address + '?' + Math.random();
        script.onload = () => done(true);
        script.onerror = () => done(false);
        document.head.append(script);
      });
      (async () => {
        if (!await load('https://plume-fixture.invalid/plain.js')) return document.title = 'Fixture missing';
        for (let turn = 0; turn < 20; ++turn) {
          if (!await load('https://blocked.plume-fixture.invalid/plain.js')) return document.title = 'Filtered';
          await new Promise(done => setTimeout(done, 250));
        }
        document.title = 'Unfiltered';
      })();
    </script>)HTML";
    return new CefStreamResourceHandler("text/html", CefStreamReader::CreateForData(filters, sizeof(filters) - 1));
  }
  // The test extension blocks the second host. Neither name exists on the network.
  if (url.starts_with("https://plume-fixture.invalid/") ||
      url.starts_with("https://blocked.plume-fixture.invalid/")) {
    static char script[] = "void 0;";
    return new CefStreamResourceHandler("text/javascript", CefStreamReader::CreateForData(script, sizeof(script) - 1));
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

CefRefPtr<CefCookieAccessFilter> PageClient::GetCookieAccessFilter(
    CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>) {
  return CookieFilter(proxy_guard_);
}

CefResourceRequestHandler::ReturnValue PageClient::OnBeforeResourceLoad(CefRefPtr<CefBrowser> browser,
                                                                        CefRefPtr<CefFrame> frame,
                                                                        CefRefPtr<CefRequest> request,
                                                                        CefRefPtr<CefCallback> callback) {
  const CefString url = request->GetURL();
  if (assistant_url && (request->GetResourceType() == RT_SUB_FRAME ||
                        (request->GetResourceType() == RT_MAIN_FRAME &&
                         (request->GetMethod() != "GET" || request->GetPostData() ||
                          url.ToString() != *assistant_url)))) return RV_CANCEL;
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
  if (request->GetResourceType() == RT_MAIN_FRAME && url.ToString().starts_with("https://")) {
    const auto destination = Bounded(url, message::kMaxAddressBytes);
    if (destination.empty() || !callback) return RV_CANCEL;
    CefRefPtr<PageClient> self(this);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self->closing_ || !self->browser_) {
        callback->Cancel();
        return;
      }
      if (self->lookup_) std::exchange(self->lookup_, nullptr)->Cancel();
      self->lookup_ = callback;
      auto event = self->Message("lookup");
      xpc_dictionary_set_int64(event, "id", ++self->lookup_id_);
      xpc_dictionary_set_string(event, "url", destination.c_str());
      Engine::Shared().Send(event);
    });
    return RV_CONTINUE_ASYNC;
  }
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
    if (grant.empty() || pending_retry_ || download_approval_ ||
        (download_navigation_ && download_navigation_->Current()) || downloads_.size() >= 16 ||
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
    if (it == downloads_.end() || it->second.generated || it->second.cancelled || it->second.path.empty() ||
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
  const auto name = ReadString(message, "name", 255);
  const auto folder = StagingObject(xpc_dictionary_get_value(message, message::kDirectory), true);
  bool current = true;
  if (download.generated) {
    auto frame = browser_->GetMainFrame();
    auto entry = browser_->GetHost()->GetVisibleNavigationEntry();
    current = visible_ && !closing_ && !browser_->IsLoading() && frame && entry &&
              entry->IsValid() && entry->GetURL() == frame->GetURL() && SecureEntry(entry) &&
              frame->GetURL().ToString() == download.document && proxy_guard_ &&
              !ShouldCancelForProxy(download.document, *proxy_guard_) &&
              !ShouldCancelForProxy(download.target, *proxy_guard_);
  }
  if (operation == "destination" && download.start && !download.cancelled && current && folder &&
      IsSpaceIdentifier(folder->filename().string()) && folder->parent_path().filename() == "Downloads" &&
      folder->parent_path().parent_path().filename() == "Application Support" &&
      name && !name->empty() && name->front() != '.' && name->find_first_of("/:\\") == std::string::npos &&
      std::none_of(name->begin(), name->end(), [](unsigned char c) { return c < 32 || c == 127; })) {
    download.path = (*folder / *name).string();
    struct stat info{};
    if (lstat(download.path.c_str(), &info) == 0 || errno != ENOENT) {
      download.path.clear();
      download.cancelled = true;
      download.start = nullptr;
      auto refused = Message("progress");
      xpc_dictionary_set_int64(refused, "id", id);
      xpc_dictionary_set_bool(refused, "complete", false);
      downloads_.erase(it);
      Engine::Shared().Send(refused);
      return;
    }
    auto start = std::move(download.start);
    start->Continue(download.path, false);
  } else {
    download.stopped_by_user = download.stopped_by_user || operation == "stopDownload";
    download.cancelled = true;
    auto control = download.control;
    if (download.start && download.path.empty()) {
      // Dropping the unexecuted destination callback cancels before any file is written.
      auto start = std::move(download.start);
      bool again = download.stopped_by_user && download.retryable && GrantRetry(id, std::move(download.source));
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

void PageClient::CancelDownloadHandoffs() {
  for (auto it = downloads_.begin(); it != downloads_.end();) {
    if (!it->second.handoff && !(it->second.generated && it->second.path.empty())) {
      ++it;
      continue;
    }
    auto retired = downloads_.extract(it++);
    if (retired.mapped().control) retired.mapped().control->Cancel();
    if (!retired.mapped().handoff) {
      auto event = Message("progress");
      xpc_dictionary_set_int64(event, "id", retired.key());
      xpc_dictionary_set_bool(event, "complete", false);
      Engine::Shared().Send(event);
    }
  }
}

void PageClient::FlushDownloadHandoffs() {
  if (!browser_ || load_in_progress_ || browser_->IsLoading()) return;
  auto frame = browser_->GetMainFrame();
  auto entry = browser_->GetHost()->GetVisibleNavigationEntry();
  const bool safe = visible_ && !closing_ && frame && entry && entry->IsValid() &&
                    entry->GetURL() == frame->GetURL() && SecureEntry(entry);
  for (auto it = downloads_.begin(); it != downloads_.end();) {
    auto& download = it->second;
    if (!download.handoff) {
      ++it;
      continue;
    }
    if (safe && download.document == frame->GetURL().ToString() && proxy_guard_ &&
        !ShouldCancelForProxy(download.source, *proxy_guard_) &&
        !ShouldCancelForProxy(download.target, *proxy_guard_)) {
      Engine::Shared().Send(download.handoff);
      download.handoff = nullptr;
      ++it;
    } else {
      auto retired = downloads_.extract(it++);
      if (retired.mapped().control) retired.mapped().control->Cancel();
    }
  }
}

bool PageClient::CanDownload(CefRefPtr<CefBrowser> browser, const CefString& url, const CefString& method) {
  if (assistant_url) return false;
  download_approval_.reset();
  auto focused = browser->GetFocusedFrame();
  auto main = browser->GetMainFrame();
  const auto document = main ? main->GetURL().ToString() : std::string();
  if ((pending_retry_ && (!pending_retry_->abandoned || pending_retry_->source == url.ToString())) ||
      !visible_ || closing_ || !focused || !focused->IsMain() || !main ||
      !DownloadAddress(url, document) || (method != "GET" && method != "POST") ||
      !proxy_guard_ || ShouldCancelForProxy(url, *proxy_guard_) ||
      ShouldCancelForProxy(document, *proxy_guard_)) {
    download_navigation_.reset();
    return false;
  }
  const bool generated = method != "GET" || url.ToString().starts_with("blob:");
  if (download_navigation_ && download_navigation_->Current() && download_navigation_->document == document &&
      (download_navigation_->target == url.ToString() || download_navigation_->original == url.ToString())) {
    download_navigation_->generated = download_navigation_->generated || generated;
    download_approval_ = download_navigation_;
  } else {
    // CanDownload itself attests to a user-initiated action. Do not let an
    // unrelated earlier navigation supply a second authorization.
    download_navigation_.reset();
    download_approval_ = DownloadIntent{url.ToString(), url.ToString(), document, generated};
  }
  download_approval_->expires =
      std::min(download_approval_->expires, std::chrono::steady_clock::now() + std::chrono::seconds(10));
  return true;
}

bool PageClient::OnBeforeDownload(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDownloadItem> item,
                                  const CefString& name, CefRefPtr<CefBeforeDownloadCallback> callback) {
  if (assistant_url) return false;
  if (!item->IsValid()) return true;
  std::string approved;
  std::string document;
  auto url = item->GetURL();
  auto original = item->GetOriginalUrl();
  uint32_t retry = 0;
  bool response = false;
  bool generated = false;
  bool confirm = false;
  if (pending_retry_ && pending_retry_->source == original.ToString()) {
    auto pending = std::exchange(pending_retry_, std::nullopt);
    retry = pending->id;
    if (!pending->abandoned && pending->source == url.ToString()) approved = std::move(pending->source);
  } else {
    auto approval = std::exchange(download_approval_, std::nullopt);
    auto navigation = std::exchange(download_navigation_, std::nullopt);
    auto main = browser->GetMainFrame();
    auto focused = browser->GetFocusedFrame();
    if (!main || !focused || !focused->IsMain()) return true;
    const auto source = main->GetURL().ToString();
    auto source_address = Parse(source);
    if (!source_address || source_address->scheme != "https" ||
        !DownloadAddress(url, source) || !DownloadAddress(original, source)) return true;
    auto matches = [&](const std::optional<DownloadIntent>& intent) {
      return intent && intent->Current() && intent->document == source && intent->original == original.ToString() &&
             intent->target == url.ToString();
    };
    // CEF may hand a navigation response directly to the download handler. Only
    // the exact native main-frame gesture and its checked redirects can authorize it.
    if (matches(navigation)) {
      response = true;
      approved = navigation->original;
      document = source;
      generated = navigation->generated;
    } else if (matches(approval)) {
      response = load_in_progress_ || browser->IsLoading();
      approved = approval->original;
      document = source;
      generated = approval->generated;
      // This callback establishes a gesture but does not identify its source frame.
      // Require native consent for a generated resource without main-frame proof.
      confirm = generated;
    } else if (!pending_retry_) {
      // CEF can surface a generated download without any original gesture or
      // originating frame. Only a same-origin target can enter a native consent
      // question, never an unverified third-party frame's address.
      const std::string original_text = original.ToString();
      const std::string target_text = url.ToString();
      const auto from = Parse(original_text.starts_with("blob:") ? original_text.substr(5) : original_text);
      const auto to = Parse(target_text.starts_with("blob:") ? target_text.substr(5) : target_text);
      if (from && to && from->origin == source_address->origin && to->origin == source_address->origin) {
        response = load_in_progress_ || browser->IsLoading();
        approved = source;
        document = source;
        generated = true;
        confirm = true;
      }
    }
  }
  if (approved.empty() || (!retry && (!visible_ || document.empty() ||
                                      document.size() > message::kMaxAddressBytes)) ||
      closing_ || downloads_.size() >= 16 ||
      !proxy_guard_ || ShouldCancelForProxy(approved, *proxy_guard_) ||
      ShouldCancelForProxy(url, *proxy_guard_) || downloads_.contains(item->GetId())) {
    if (retry) RejectRetry(retry);
    return true;  // Dropping the callback cancels the unapproved download.
  }
  auto& download = downloads_[item->GetId()];
  download.start = callback;
  download.source = generated ? document : approved;
  download.target = url.ToString();
  download.generated = generated;
  download.document = document;
  download.retryable = !generated && approved == download.target;
  auto event = Message("download");
  xpc_dictionary_set_int64(event, "id", item->GetId());
  xpc_dictionary_set_int64(event, "retry", retry);
  xpc_dictionary_set_string(event, "url", download.source.c_str());
  xpc_dictionary_set_bool(event, "generated", generated);
  xpc_dictionary_set_bool(event, "confirm", confirm);
  if (!retry) xpc_dictionary_set_string(event, "document", document.c_str());
  xpc_dictionary_set_string(event, "name", Bounded(name, 512).c_str());
  xpc_dictionary_set_string(event, "mime", Bounded(item->GetMimeType(), 256).c_str());
  if (response || generated) {
    // The previous committed page survives attachment navigation. Wait for CEF
    // to finish that provisional load before asking its native download owner.
    download.document = std::move(document);
    download.handoff = event;
    FlushDownloadHandoffs();
  } else {
    Engine::Shared().Send(event);
  }
  return true;
}

void PageClient::OnDownloadUpdated(CefRefPtr<CefBrowser>, CefRefPtr<CefDownloadItem> item,
                                   CefRefPtr<CefDownloadItemCallback> callback) {
  if (!item->IsValid()) return;
  auto it = downloads_.find(item->GetId());
  if (it == downloads_.end()) return;
  auto& download = it->second;
  if (item->IsInProgress() && (download.cancelled || !proxy_guard_ ||
                              ShouldCancelForProxy(item->GetURL(), *proxy_guard_) ||
                              (download.generated && (!DownloadAddress(item->GetURL(), download.document) ||
                               ShouldCancelForProxy(download.document, *proxy_guard_))))) {
    download.cancelled = true;
    callback->Cancel();
    return;
  }
  if (download.handoff) {
    if (item->IsInProgress()) {
      download.control = callback;
    } else {
      downloads_.erase(it);
    }
    return;
  }
  auto event = Message("progress");
  xpc_dictionary_set_int64(event, "id", item->GetId());
  xpc_dictionary_set_int64(event, "percent", item->GetPercentComplete());
  xpc_dictionary_set_int64(event, "received", item->GetReceivedBytes());
  if (item->IsInProgress()) {
    download.control = callback;
    xpc_dictionary_set_bool(event, "paused", item->IsPaused());
    xpc_dictionary_set_bool(event, "canPause", !download.generated && !download.path.empty());
  } else {
    bool success = item->IsComplete() && !download.cancelled && !download.path.empty() &&
                   item->GetFullPath().ToString() == download.path;
    bool again = download.retryable && (!download.cancelled || download.stopped_by_user) &&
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
  picker_waiting_ = false;
  auto picker = std::move(picker_);
  auto media = std::move(media_);
  auto waiting = std::exchange(waiting_device_, std::nullopt);
  if (waiting) waiting->callback->Cancel();
  if (picker) picker->Cancel();
  if (media) media->Cancel();
}

bool PageClient::OnSelectClientCertificate(CefRefPtr<CefBrowser>, bool is_proxy, const CefString& host, int port,
                                           const X509CertificateList& certificates,
                                           CefRefPtr<CefSelectClientCertificateCallback> callback) {
  CEF_REQUIRE_UI_THREAD();
  const std::string server = "https://" + host.ToString() + ":" + std::to_string(port);
  const auto opening = opening_.empty() ? std::nullopt : Parse(opening_);
  // A certificate names its owner, so Chromium never picks one or shows its own window.
  if (is_proxy || certificates.empty() || closing_ || assistant_url || certificates_.size() >= 8) {
    callback->Select(nullptr);
    return true;
  }
  CertificateRequest request;
  request.callback = callback;
  auto names = CefListValue::Create();
  for (const auto& certificate : certificates) {
    if (request.certificates.size() == 20) break;
    const auto bytes = certificate->GetDEREncoded();
    const auto subject = certificate->GetSubject();
    if (!bytes || !subject || !bytes->GetSize()) continue;
    std::vector<unsigned char> der(bytes->GetSize());
    bytes->GetData(der.data(), der.size(), 0);
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(der.data(), static_cast<CC_LONG>(der.size()), digest);
    auto entry = CefListValue::Create();
    entry->SetString(0, Bounded(subject->GetDisplayName(), 512));
    entry->SetString(1, CefBase64Encode(digest, sizeof(digest)));
    names->SetList(request.certificates.size(), entry);
    request.certificates.push_back(certificate);
  }
  auto value = CefValue::Create();
  value->SetList(names);
  const std::string json = CefWriteJSON(value, JSON_WRITER_DEFAULT);
  if (request.certificates.empty() || json.empty()) {
    callback->Select(nullptr);
    return true;
  }
  const int64_t id = ++certificate_count_;
  certificates_[id] = request;
  auto message = Message(message::kCertificate);
  xpc_dictionary_set_int64(message, "id", id);
  xpc_dictionary_set_string(message, "site", Bounded(server, message::kMaxAddressBytes).c_str());
  xpc_dictionary_set_bool(message, "main", opening && opening->origin == server);
  xpc_dictionary_set_data(message, "values", json.data(), json.size());
  Engine::Shared().Send(message);
  return true;
}

void PageClient::CancelSignIn() {
  for (auto& [id, request] : std::exchange(certificates_, {})) request.callback->Select(nullptr);
  if (auto sign_in = std::exchange(sign_in_, nullptr)) sign_in->Cancel();
}

void PageClient::AskSignIn(const std::string& origin, const std::string& host, int port,
                           CefRefPtr<CefAuthCallback> callback) {
  // A picture or frame from another server must never open a password question.
  const auto asking = Parse(origin);
  const auto opening = opening_.empty() ? std::nullopt : Parse(opening_);
  const std::string server = "https://" + host + ":" + std::to_string(port);
  if (closing_ || !visible_ || assistant_url || sign_in_ || !asking || !opening ||
      asking->origin != opening->origin || server != opening->origin || sign_in_attempts_ >= 5) {
    callback->Cancel();
    return;
  }
  sign_in_ = callback;
  auto message = Message(message::kSignIn);
  xpc_dictionary_set_string(message, "site", Bounded(opening->origin, message::kMaxAddressBytes).c_str());
  xpc_dictionary_set_bool(message, "retry", sign_in_attempts_++ > 0);
  Engine::Shared().Send(message);
}

bool PageClient::OneSite() const {
  // CEF names no frame for a file request or a drop. With one origin in every frame, or blank ones that inherit it,
  // nobody else can be meant.
  if (!browser_ || !visible_ || closing_) return false;
  const auto top = Parse(browser_->GetMainFrame()->GetURL());
  std::vector<CefString> frames;
  browser_->GetFrameIdentifiers(frames);
  return top && !frames.empty() && std::all_of(frames.begin(), frames.end(), [&](const CefString& id) {
    const auto frame = browser_->GetFrameByIdentifier(id);
    if (!frame || !frame->IsValid()) return false;
    const auto url = frame->GetURL().ToString();
    const auto address = Parse(url);
    return url.empty() || url == "about:blank" || (address && address->origin == top->origin);
  });
}

bool PageClient::OnFileDialog(CefRefPtr<CefBrowser> browser, FileDialogMode mode, const CefString&,
                               const CefString&, const std::vector<CefString>&, const std::vector<CefString>&,
                               const std::vector<CefString>&, CefRefPtr<CefFileDialogCallback> callback) {
  const auto url = browser->GetMainFrame()->GetURL();
  if (picker_ || media_ || !visible_ || closing_ || !url.ToString().starts_with("https://") ||
      (mode != FILE_DIALOG_OPEN && mode != FILE_DIALOG_OPEN_MULTIPLE)) {
    callback->Cancel();
    return true;
  }
  picker_ = callback;
  multiple_ = mode == FILE_DIALOG_OPEN_MULTIPLE;
  if (OneSite()) {
    AskForFiles();
    return true;
  }
  picker_waiting_ = true;
  DecidePicker();
  if (!picker_waiting_) return true;
  // A page too busy to say what was clicked gets no files.
  const CefRefPtr<PageClient> self(this);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (self->picker_waiting_ && self->picker_ == callback) self->CancelQuestions();
  });
  return true;
}

void PageClient::DecidePicker() {
  if (!picker_waiting_ || !presses_.empty()) return;
  if (!EmbeddedSitesAreQuiet()) return CancelQuestions();
  AskForFiles();
}

void PageClient::AskForFiles() {
  picker_waiting_ = false;
  auto event = Message("upload");
  xpc_dictionary_set_int64(event, "id", ++question_);
  xpc_dictionary_set_string(event, "url",
                            Bounded(browser_->GetMainFrame()->GetURL(), message::kMaxAddressBytes).c_str());
  xpc_dictionary_set_bool(event, "multiple", multiple_);
  Engine::Shared().Send(event);
}

// CEF doesn't say which frame asks for files. Chromium lets a frame ask only for five seconds after input in it, and
// input in the page never counts for a website embedded in it. So the page is asking once every such website has been
// left alone for longer.
namespace {
constexpr auto kInputLifetime = std::chrono::seconds(6);

/// How long an approved microphone or camera may take to start.
constexpr auto kCaptureStart = std::chrono::seconds(5);
}

bool PageClient::IsOwn(CefRefPtr<CefFrame> frame) const {
  if (!frame || !frame->IsValid()) return false;
  if (frame->IsMain()) return true;
  const auto address = Parse(frame->GetURL());
  const auto top = Parse(browser_->GetMainFrame()->GetURL());
  return address && top && address->origin == top->origin;
}

int PageClient::AskSpot(const CefMouseEvent& event) {
  auto question = CefProcessMessage::Create(message::kSpot);
  question->GetArgumentList()->SetInt(0, ++spot_id_);
  question->GetArgumentList()->SetDouble(1, static_cast<double>(event.x) / std::max(1, width_));
  question->GetArgumentList()->SetDouble(2, static_cast<double>(event.y) / std::max(1, height_));
  // How many frames the page should find in its own document, and how many are inside other frames.
  int direct = 0, nested = 0;
  std::vector<CefString> frames;
  browser_->GetFrameIdentifiers(frames);
  for (const auto& id : frames) {
    const auto frame = browser_->GetFrameByIdentifier(id);
    if (!frame || !frame->IsValid() || frame->IsMain()) continue;
    const auto parent = frame->GetParent();
    ++(parent && parent->IsMain() ? direct : nested);
  }
  question->GetArgumentList()->SetInt(3, direct);
  question->GetArgumentList()->SetInt(4, nested);
  browser_->GetMainFrame()->SendProcessMessage(PID_RENDERER, question);
  return spot_id_;
}

void PageClient::NotePress(const CefMouseEvent& event) {
  if (OneSite()) return;
  // A second button goes to whatever the first one holds.
  const auto buttons = event.modifiers &
                       (EVENTFLAG_LEFT_MOUSE_BUTTON | EVENTFLAG_MIDDLE_MOUSE_BUTTON | EVENTFLAG_RIGHT_MOUSE_BUTTON);
  if (buttons & (buttons - 1)) return NoteEmbeddedInput();
  if (popup_rect_.Contains(event.x, event.y)) {
    // The document can't see an open list. It belongs to whoever had input before it opened.
    if (!IsOwn(browser_->GetFocusedFrame()) || !touched_.empty() || !presses_.empty() ||
        embedded_input_at_ + kInputLifetime > popup_at_) NoteEmbeddedInput();
    return;
  }
  if (presses_.size() >= 64) return NoteEmbeddedInput();
  presses_.insert(AskSpot(event));
}

void PageClient::NoteTyping() {
  if (!OneSite() && !IsOwn(browser_->GetFocusedFrame())) NoteEmbeddedInput();
}

void PageClient::NoteEmbeddedInput() {
  embedded_input_at_ = std::chrono::steady_clock::now();
  std::vector<CefString> frames;
  browser_->GetFrameIdentifiers(frames);
  for (const auto& id : frames) {
    const auto frame = browser_->GetFrameByIdentifier(id);
    if (!frame || !frame->IsValid() || IsOwn(frame)) continue;
    // A website that blocks its own thread handles the input late, so wait for its answer before counting.
    auto question = CefProcessMessage::Create(message::kTouched);
    question->GetArgumentList()->SetInt(0, touched_[id.ToString()] = ++spot_id_);
    frame->SendProcessMessage(PID_RENDERER, question);
  }
}

bool PageClient::EmbeddedSitesAreQuiet() {
  std::erase_if(touched_, [&](const auto& item) {
    const auto frame = browser_->GetFrameByIdentifier(item.first);
    return !frame || !frame->IsValid();
  });
  return touched_.empty() && embedded_input_at_ + kInputLifetime < std::chrono::steady_clock::now();
}

void PageClient::Answer(xpc_object_t reply) {
  if (xpc_dictionary_get_int64(reply, "id") != question_) return;
  if (!visible_ || closing_) return CancelQuestions();
  const bool accepted = xpc_dictionary_get_bool(reply, "accept");
  if (media_) {
    auto media = std::move(media_);
    if (accepted) {
      const auto frame = browser_ ? browser_->GetMainFrame() : nullptr;
      const auto top = frame && frame->IsValid() ? Parse(frame->GetURL()) : std::nullopt;
      if (!top || top->origin != requested_origin_) {
        media->Cancel();
        return CancelQuestions();
      }
      media_granted_ = true;
      capture_due_ = std::chrono::steady_clock::now() + kCaptureStart;
      capture_awaited_ = requested_;
      if (requested_ & CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE) approved_microphone_ = requested_origin_;
      media->Continue(requested_);
    } else {
      media->Cancel();
    }
    if (auto next = std::exchange(waiting_device_, std::nullopt)) {
      if (!browser_ || !next->frame->IsValid() || media_) next->callback->Cancel();
      else OnRequestMediaAccessPermission(browser_, next->frame, next->origin, next->mask, next->callback);
    }
  } else if (picker_ && !picker_waiting_) {
    if (!accepted) return CancelQuestions();
    auto list = xpc_dictionary_get_array(reply, message::kFiles);
    // Chromium hands these only to the frame that asked, and a new document cancels the question.
    const auto paths = StagedFiles(list, multiple_ ? 64 : 1);
    if (!paths) return CancelQuestions();
    auto picker = std::move(picker_);
    picker->Continue(*paths);
  }
}

void PageClient::EndMicrophone() {
  const auto origin = std::exchange(approved_microphone_, {});
  if (std::exchange(microphone_active_, false)) Engine::Shared().LiveMicrophone(identifier_, origin, false);
}

void PageClient::OnMediaAccessChange(CefRefPtr<CefBrowser> browser, bool video, bool audio) {
  ++capture_change_;
  const bool heard = audio || !(capture_awaited_ & CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE);
  const bool seen = video || !(capture_awaited_ & ~CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE);
  if (heard && seen) capture_due_ = {};
  // A site that changes its microphone or camera can stop the old one after Plume approved the new one and before the
  // new one runs. Reporting an end then would take back the approval, and the new device would close the page.
  if (!video && !audio && media_granted_ && std::chrono::steady_clock::now() < capture_due_) {
    return EndCapture(browser, capture_change_);
  }
  ReportCapture(browser, video, audio);
}

/// Reports the end of capture unless something started meanwhile, once the approved device had its time to start.
void PageClient::EndCapture(CefRefPtr<CefBrowser> browser, uint64_t change) {
  if (change != capture_change_ || !media_granted_ || closing_) return;
  const auto rest = std::chrono::ceil<std::chrono::milliseconds>(capture_due_ - std::chrono::steady_clock::now());
  if (rest.count() <= 0) return ReportCapture(browser, false, false);
  CefPostDelayedTask(TID_UI, base::BindOnce(&PageClient::EndCapture, CefRefPtr<PageClient>(this), browser, change),
                     rest.count());
}

void PageClient::ReportCapture(CefRefPtr<CefBrowser> browser, bool video, bool audio) {
  if (!audio && (microphone_active_ || !video)) {
    EndMicrophone();
  } else if (audio && !microphone_active_ && !closing_ && media_granted_ && allow_peers &&
             browser_ && browser_->IsSame(browser) && !approved_microphone_.empty()) {
    const auto frame = browser->GetMainFrame();
    const auto entry = browser->GetHost()->GetVisibleNavigationEntry();
    const auto top = frame && frame->IsValid() ? Parse(frame->GetURL()) : std::nullopt;
    if (top && top->origin == approved_microphone_ && entry && entry->IsValid() &&
        entry->GetURL() == frame->GetURL() && SecureEntry(entry)) {
      microphone_active_ = true;
      Engine::Shared().LiveMicrophone(identifier_, approved_microphone_, true);
    }
  }
  preview_capture_active_ = video || audio;
  if (preview_capture_active_) InvalidatePreview();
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
  if (!visible_ || closing_ || picker_ || !frame || !frame->IsValid() || !frame->IsMain() ||
      !source || !top || source->scheme != "https" || source->origin != top->origin ||
      !requested || (requested != screen && (requested & ~devices))) {
    callback->Cancel();
    return true;
  }
  if (media_) {
    // Hold a separate device request, including a microphone-only fallback
    // while combined audio/video consent is pending. Never split a CEF mask.
    if (!waiting_device_ && requested_ != screen && requested != screen && requested_ != requested &&
        requested != devices) {
      waiting_device_ = WaitingDevice{frame, origin, requested, callback};
    } else {
      callback->Cancel();
    }
    return true;
  }
  media_ = callback;
  requested_ = requested;
  requested_origin_ = source->origin;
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
  // The secondary prompt lacks frame proof. Only the verified capture flow can
  // grant devices. Dismiss duplicates without recording a denial for the site.
  constexpr uint32_t media = CEF_PERMISSION_TYPE_MIC_STREAM | CEF_PERMISSION_TYPE_CAMERA_STREAM;
  callback->Continue(requested && !(requested & ~media) ? CEF_PERMISSION_RESULT_DISMISS
                                                        : CEF_PERMISSION_RESULT_DENY);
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
  // Chromium asks only after the person used a page that says it holds unsent work.
  // Its own message text could mislead, so Plume writes the question.
  if (dialog_ || !visible_ || closing_) {
    callback->Continue(true, CefString());
    return true;
  }
  dialog_ = callback;
  xpc_object_t message = Message(message::kDialog);
  xpc_dictionary_set_string(message, "kind", "leave");
  xpc_dictionary_set_string(message, "site",
                            Bounded(browser->GetMainFrame()->GetURL(), message::kMaxAddressBytes).c_str());
  Engine::Shared().Send(message);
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
  menu_picture_.reset();
  xpc_object_t message = Message(message::kMenu);
  xpc_dictionary_set_int64(message, "x", params->GetXCoord());
  xpc_dictionary_set_int64(message, "y", params->GetYCoord());
  xpc_dictionary_set_string(message, "link", Bounded(params->GetLinkUrl(), message::kMaxAddressBytes).c_str());
  if (frame && frame->IsMain()) {
    xpc_dictionary_set_string(message, "document", Bounded(frame->GetURL(), message::kMaxAddressBytes).c_str());
    if (params->GetMediaType() == CM_MEDIATYPE_IMAGE) {
      xpc_dictionary_set_string(message, "image", Bounded(params->GetSourceUrl(), message::kMaxAddressBytes).c_str());
      // The address stays here. Pictures inside a page can have very long ones.
      const auto url = params->GetSourceUrl().ToString();
      const auto document = frame->GetURL().ToString();
      if (params->HasImageContents() && url.size() <= message::kMaxPictureBytes && CopiableImage(url, document)) {
        menu_picture_ = MenuPicture{url, document};
        xpc_dictionary_set_bool(message, "copies", true);
      }
    }
  }
  xpc_dictionary_set_string(message, "selection",
                            Bounded(params->GetSelectionText(), message::kMaxTextBytes).c_str());
  xpc_dictionary_set_bool(message, "editable", params->IsEditable());
  const auto word = Bounded(params->GetMisspelledWord(), 256);
  if (params->IsEditable() && !word.empty()) {
    std::vector<CefString> guesses;
    std::string list;
    params->GetDictionarySuggestions(guesses);
    xpc_dictionary_set_string(message, "misspelled", word.c_str());
    for (size_t i = 0; i < std::min<size_t>(guesses.size(), 5); ++i) list += Bounded(guesses[i], 256) + "\n";
    xpc_dictionary_set_string(message, "guesses", list.c_str());
  }
  xpc_dictionary_set_uint64(message, "flags", params->GetEditStateFlags());
  Engine::Shared().Send(message);
}

}  // namespace plume
