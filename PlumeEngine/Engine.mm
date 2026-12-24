#include "Engine.h"

#if defined(PLUME_FIXTURES)
#import <Foundation/Foundation.h>
#endif

#include <dispatch/dispatch.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <algorithm>

#include <filesystem>
#include <fstream>
#include <iterator>
#include <sstream>
#include <string>

#include "Extensions.h"
#include "Messages.h"
#include "PageClient.h"
#include "include/cef_file_util.h"
#include "include/cef_parser.h"
#include "include/cef_preference.h"
#include "include/cef_task.h"
#include "include/cef_values.h"
#include "include/cef_version.h"
#include "include/base/cef_bind.h"
#include "include/base/cef_callback.h"

namespace plume {

namespace {

// Fail-closed PAC script used whenever a context has no validated proxy settings yet.
// Base64 of: function FindProxyForURL(url, host) { return "PROXY 127.0.0.1:9"; }
constexpr char kFailClosedPacDataUrl[] =
    "data:application/x-ns-proxy-autoconfig;base64,"
    "ZnVuY3Rpb24gRmluZFByb3h5Rm9yVVJMKHVybCwgaG9zdCkgeyByZXR1cm4gIlBST1hZIDEyNy4wLjAuMTo5IjsgfQ==";

constexpr char kPacDataPrefix[] = "data:application/x-ns-proxy-autoconfig;base64,";

// Chromium features that call Google or other services in the background. Each one was seen on the
// wire in an offline test with this build, or is documented to phone home (see Security.md).
constexpr char kQuietFeatures[] =
    "OptimizationHints,OptimizationGuideModelExecution,OptimizationTargetPrediction,ModelQualityLogging,"
    "MediaRouter,SafeBrowsing,NetworkTimeServiceQuerying,AimEnabled,AimServerEligibilityEnabled,"
    "AimServerRequestOnStartupEnabled,OnDeviceModelBackgroundDownload,"
    // Autofill would send Google the shape of every form, and Translate the languages.
    "AutofillServerCommunication,Translate,TranslateUI";

/// How long a new engine waits for Plume, whose message started it.
constexpr double kHelloSeconds = 10;

std::optional<std::string> ReadBytes(xpc_object_t message, const char* key, size_t limit) {
  size_t size = 0;
  const void* bytes = xpc_dictionary_get_data(message, key, &size);
  if (!bytes || size == 0 || size > limit) return std::nullopt;
  return std::string(static_cast<const char*>(bytes), size);
}

std::string LowerASCII(std::string value) {
  for (char& ch : value) {
    if (ch >= 'A' && ch <= 'Z') {
      ch = static_cast<char>(ch - 'A' + 'a');
    }
  }
  return value;
}

bool IsLoopbackHost(std::string host) {
  host = LowerASCII(std::move(host));
  if (host.size() >= 2 && host.front() == '[' && host.back() == ']') {
    host = host.substr(1, host.size() - 2);
  }
  while (!host.empty() && host.back() == '.') {
    host.pop_back();
  }
  // Chromium writes ::ffff:127.0.0.1 this way.
  if (host == "localhost" || host == "::1" || (host.starts_with("::ffff:7f") && host.find(':', 9) == 11)) {
    return true;
  }
  if (host.size() > 10 && host.compare(host.size() - 10, 10, ".localhost") == 0) {
    return true;
  }
  in_addr address{};
  return host.find('\0') == std::string::npos && inet_pton(AF_INET, host.c_str(), &address) == 1 &&
         (ntohl(address.s_addr) >> 24) == 127;
}

/// Decodes a path and lowers its case, as Plume does with its rules, so an escaped letter can't hide one.
std::string PlainPath(const std::string& path) {
  auto digit = [](char ch) -> int {
    if (ch >= '0' && ch <= '9') return ch - '0';
    if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
    if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
    return -1;
  };
  std::string plain;
  plain.reserve(path.size());
  for (size_t index = 0; index < path.size(); ++index) {
    if (path[index] == '%' && index + 2 < path.size()) {
      const int high = digit(path[index + 1]), low = digit(path[index + 2]);
      if (high >= 0 && low >= 0) {
        plain.push_back(static_cast<char>(high * 16 + low));
        index += 2;
        continue;
      }
    }
    plain.push_back(path[index]);
  }
  return LowerASCII(std::move(plain));
}

bool PathForbids(const std::vector<PathRule>& rules, std::string host, const std::string& raw_path) {
  host = LowerASCII(std::move(host));
  while (!host.empty() && host.back() == '.') host.pop_back();
  const std::string dotted = "." + host + ".";
  const std::string path = PlainPath(raw_path);
  bool held = false, routed = false;
  for (const auto& rule : rules) {
    if (rule.verdict == PathRule::kRouted) {
      routed = routed || host == rule.host || host.ends_with("." + rule.host);
      continue;
    }
    if (!rule.host.empty() && dotted.find("." + rule.host + ".") == std::string::npos) continue;
    if (path.find(rule.path) == std::string::npos) continue;
    if (rule.verdict == PathRule::kBlock) return true;
    held = true;
  }
  return held && !routed;
}

/// Reads the rules about paths. Nothing comes back when one of them is malformed.
std::optional<std::vector<PathRule>> ReadPaths(xpc_object_t list) {
  std::vector<PathRule> rules;
  if (!list) return rules;
  if (xpc_get_type(list) != XPC_TYPE_ARRAY || xpc_array_get_count(list) > message::kMaxPathRules) return std::nullopt;
  const size_t count = xpc_array_get_count(list);
  rules.reserve(count);
  for (size_t index = 0; index < count; ++index) {
    xpc_object_t item = xpc_array_get_value(list, index);
    if (xpc_get_type(item) != XPC_TYPE_STRING || xpc_string_get_length(item) > message::kMaxPathRuleBytes) {
      return std::nullopt;
    }
    const std::string line(xpc_string_get_string_ptr(item), xpc_string_get_length(item));
    const size_t first = line.find('\n');
    const size_t second = first == std::string::npos ? first : line.find('\n', first + 1);
    if (second == std::string::npos || line.find('\n', second + 1) != std::string::npos) return std::nullopt;
    const std::string verdict = line.substr(0, first);
    PathRule rule{PathRule::kBlock, line.substr(first + 1, second - first - 1), line.substr(second + 1)};
    if (verdict == "needsRoute") {
      rule.verdict = PathRule::kNeedsRoute;
    } else if (verdict == "routed" && !rule.host.empty()) {
      rule.verdict = PathRule::kRouted;
    } else if (verdict != "block") {
      return std::nullopt;
    }
    rules.push_back(std::move(rule));
  }
  return rules;
}

void ErasureReply(const std::string& request, bool ok) {
  auto event = xpc_dictionary_create_empty();
  xpc_dictionary_set_string(event, message::kOperation, message::kErased);
  xpc_dictionary_set_string(event, "request", request.c_str());
  xpc_dictionary_set_bool(event, "ok", ok);
  Engine::Shared().Send(event);
}

// Answers once Chromium has had its turn to read and apply a list.
// Chromium reads the file at normal priority, hands it to the UI thread and takes it apart at the lowest priority.
void AfterSecurityList(const std::string& path, const std::string& request, int rounds) {
  if (CefCurrentlyOn(TID_FILE_USER_VISIBLE)) {
    std::ifstream file(path, std::ios::binary);
    const std::string list{std::istreambuf_iterator<char>(file), {}};
    CefPostTask(TID_UI, base::BindOnce(&AfterSecurityList, path, request, rounds));
  } else if (!CefCurrentlyOn(TID_UI)) {
    CefPostTask(TID_UI, base::BindOnce(&AfterSecurityList, path, request, rounds - 1));
  } else if (rounds > 0) {
    CefPostTask(TID_FILE_BACKGROUND, base::BindOnce(&AfterSecurityList, path, request, rounds));
  } else {
    ErasureReply(request, true);
  }
}

// Answers a change of rules once the connections made under the old ones are closed.
class ConnectionsClosed final : public CefCompletionCallback {
 public:
  explicit ConnectionsClosed(std::string request) : request_(std::move(request)) {}
  void OnComplete() override { ErasureReply(request_, true); }
 private:
  const std::string request_;
  IMPLEMENT_REFCOUNTING(ConnectionsClosed);
};

class CookieDeletion final : public CefDeleteCookiesCallback {
 public:
  explicit CookieDeletion(std::string request) : request_(std::move(request)) {}
  void OnComplete(int count) override { ErasureReply(request_, count >= 0); }
 private:
  const std::string request_;
  IMPLEMENT_REFCOUNTING(CookieDeletion);
};

// Reports one profile's finished cookie write during quit.
class CookieSave final : public CefCompletionCallback {
 public:
  void OnComplete() override { Engine::Shared().CookiesSaved(); }
 private:
  IMPLEMENT_REFCOUNTING(CookieSave);
};

// The longest quit waits for cookie writes before closing pages anyway.
constexpr int64_t kCookieSaveSeconds = 3;

void EraseHost(CefRefPtr<CefRequestContext> context, const std::string& host, const std::string& request) {
  const auto manager = context->GetCookieManager(nullptr);
  if (!manager || !manager->DeleteCookies("https://" + host + "/", "", new CookieDeletion(request))) {
    ErasureReply(request, false);
  }
}

// Used only until Chromium's own site-based blocking is verified: cookies for the page's exact host.
class FirstPartyCookies final : public CefCookieAccessFilter {
 public:
  bool CanSendCookie(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest> request,
                     const CefCookie&) override { return Permitted(request); }
  bool CanSaveCookie(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest> request,
                     CefRefPtr<CefResponse>, const CefCookie&) override { return Permitted(request); }
 private:
  static bool Permitted(CefRefPtr<CefRequest> request) {
    if (!request) return false;
    if (request->GetResourceType() == RT_MAIN_FRAME) return true;
    CefURLParts top, target;
    return CefParseURL(request->GetFirstPartyForCookies(), top) && CefParseURL(request->GetURL(), target) &&
           !CefString(&top.host).empty() && CefString(&top.host) == CefString(&target.host) &&
           CefString(&top.scheme) == CefString(&target.scheme);
  }
  IMPLEMENT_REFCOUNTING(FirstPartyCookies);
};

class ContextResourceHandler : public CefResourceRequestHandler {
 public:
  explicit ContextResourceHandler(std::shared_ptr<ProxyGuard> guard) : guard_(std::move(guard)) {}

  CefRefPtr<CefCookieAccessFilter> GetCookieAccessFilter(
      CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>) override {
    return CookieFilter(guard_);
  }

  ReturnValue OnBeforeResourceLoad(CefRefPtr<CefBrowser> browser,
                                   CefRefPtr<CefFrame> frame,
                                   CefRefPtr<CefRequest> request,
                                   CefRefPtr<CefCallback> callback) override {
    if (IsStarterTracker(request)) return RV_CANCEL;
    if (guard_ && ShouldCancelForProxy(request->GetURL(), *guard_)) {
      return RV_CANCEL;
    }
    request->SetHeaderByName("Sec-GPC", "1", true);
    return RV_CONTINUE;
  }

 private:
  std::shared_ptr<ProxyGuard> guard_;
  IMPLEMENT_REFCOUNTING(ContextResourceHandler);
};

class ProxyContextHandler : public CefRequestContextHandler {
 public:
  ProxyContextHandler(std::string key, std::shared_ptr<ProxyGuard> guard)
      : key_(std::move(key)), guard_(std::move(guard)), resource_handler_(new ContextResourceHandler(guard_)) {}

  void OnRequestContextInitialized(CefRefPtr<CefRequestContext> request_context) override {
    Engine::Shared().ContextInitialized(key_, request_context);
  }

  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(CefRefPtr<CefBrowser> browser,
                                                                 CefRefPtr<CefFrame> frame,
                                                                 CefRefPtr<CefRequest> request,
                                                                 bool is_navigation,
                                                                 bool is_download,
                                                                 const CefString& request_initiator,
                                                                 bool& disable_default_handling) override {
    if (auto bridge = ExtensionRequest(request, guard_->space, request_initiator)) return bridge;
    return resource_handler_;
  }

 private:
  const std::string key_;
  std::shared_ptr<ProxyGuard> guard_;
  CefRefPtr<ContextResourceHandler> resource_handler_;
  IMPLEMENT_REFCOUNTING(ProxyContextHandler);
};

#if defined(PLUME_FIXTURES)
std::atomic<int> requests_outside_spaces{0};
#endif

/// Cancels everything, whoever asks.
class ClosedProfile final : public CefRequestContextHandler, public CefResourceRequestHandler {
 public:
  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>,
                                                                 CefRefPtr<CefRequest>, bool, bool,
                                                                 const CefString& request_initiator, bool&) override {
#if defined(PLUME_FIXTURES)
    if (request_initiator.ToString().starts_with("chrome-extension://")) ++requests_outside_spaces;
#endif
    return this;
  }
  ReturnValue OnBeforeResourceLoad(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>,
                                   CefRefPtr<CefCallback>) override {
    return RV_CANCEL;
  }

 private:
  IMPLEMENT_REFCOUNTING(ClosedProfile);
};

bool IsIdentifier(const std::string& value) {
  if (value.empty() || value.size() > message::kMaxIdentifierBytes) {
    return false;
  }
  for (char character : value) {
    const bool allowed = (character >= 'a' && character <= 'z') || (character >= 'A' && character <= 'Z') ||
                         (character >= '0' && character <= '9') || character == '-';
    if (!allowed) {
      return false;
    }
  }
  return true;
}

}  // namespace

CefRefPtr<CefCookieAccessFilter> CookieFilter(const std::shared_ptr<ProxyGuard>& guard) {
  if (guard && !guard->block_third_party.load(std::memory_order_acquire)) return nullptr;
  // Chromium already blocks by site, so subdomains of the page's site keep their cookies.
  if (guard && guard->site_cookies.load(std::memory_order_acquire)) return nullptr;
  return new FirstPartyCookies();
}

std::optional<std::string> ReadString(xpc_object_t message, const char* key, size_t limit) {
  xpc_object_t object = xpc_dictionary_get_value(message, key);
  if (!object || xpc_get_type(object) != XPC_TYPE_STRING) {
    return std::nullopt;
  }
  const size_t length = xpc_string_get_length(object);
  if (length > limit) {
    return std::nullopt;
  }
  return std::string(xpc_string_get_string_ptr(object), length);
}

// CEF requires paths. Resolve only a descriptor owned by this user and recheck the
// directory entry immediately before returning it. No client-supplied absolute path is used.
std::optional<std::filesystem::path> StagingObject(xpc_object_t object, bool directory) {
  if (!object || xpc_get_type(object) != XPC_TYPE_FD) return std::nullopt;
  const int fd = xpc_fd_dup(object);
  if (fd < 0) return std::nullopt;
  char name[PATH_MAX]{};
  struct stat info{}, actual{};
  const bool valid = fstat(fd, &info) == 0 && info.st_uid == geteuid() &&
      (fcntl(fd, F_GETFL) & O_ACCMODE) == O_RDONLY &&
      (directory ? S_ISDIR(info.st_mode) : (S_ISREG(info.st_mode) && info.st_nlink == 1)) &&
      (info.st_mode & 0077) == 0 && fcntl(fd, F_GETPATH, name) == 0 && name[0] == '/' &&
      lstat(name, &actual) == 0 && info.st_dev == actual.st_dev && info.st_ino == actual.st_ino;
  close(fd);
  if (!valid) return std::nullopt;
  return std::filesystem::path(name);
}

bool IsStarterTracker(CefRefPtr<CefRequest> request) {
  if (request->GetResourceType() == RT_MAIN_FRAME) return false;
  CefURLParts parts;
  if (!CefParseURL(request->GetURL(), parts)) return true;
  auto host = LowerASCII(CefString(&parts.host).ToString());
  if (host.ends_with(".")) host.pop_back();
  for (const std::string_view domain : {"doubleclick.net", "google-analytics.com", "googlesyndication.com",
                                        "connect.facebook.net"}) {
    if (host == domain || (host.size() > domain.size() && host.ends_with(domain) &&
                          host[host.size() - domain.size() - 1] == '.')) return true;
  }
  return false;
}

bool ShouldCancelForProxy(const CefString& url, const ProxyGuard& guard) {
  CefURLParts parts;
  if (!CefParseURL(url, parts)) {
    return true;
  }
  const std::string scheme = LowerASCII(CefString(&parts.scheme).ToString());
  if (scheme == "about" || scheme == "data" || scheme == "blob" || scheme == "chrome-extension") {
    return false;
  }
  if (!guard.ready.load(std::memory_order_acquire)) {
    return true;
  }
  const int mode = guard.block_mode.load(std::memory_order_acquire);
  if (mode == ProxyGuard::kBlockAll) {
    return true;
  }
  if (mode == ProxyGuard::kBlockNonLoopback) {
    return !IsLoopbackHost(CefString(&parts.host).ToString());
  }
  if (!guard.has_paths.load(std::memory_order_acquire)) {
    return false;
  }
  std::shared_ptr<const std::vector<PathRule>> paths;
  {
    std::lock_guard<std::mutex> lock(guard.path_mutex);
    paths = guard.paths;
  }
  return paths && PathForbids(*paths, CefString(&parts.host).ToString(), CefString(&parts.path).ToString());
}

// MARK: Chromium switches

EngineApp::EngineApp(std::string extensions) : extensions_(std::move(extensions)) {}

void EngineApp::OnBeforeCommandLineProcessing(const CefString& process_type,
                                              CefRefPtr<CefCommandLine> command_line) {
  if (!process_type.empty()) {
    return;
  }
#if defined(PLUME_FIXTURES)
  // A separately identified offline test host may exercise the real media callback without any device.
  if ([NSBundle.mainBundle.bundleIdentifier hasSuffix:@".offlineaudit.debug.Engine.Browser"]) {
    command_line->AppendSwitch("use-fake-device-for-media-stream");
  }
#endif
  command_line->AppendSwitch("disable-background-networking");
  command_line->AppendSwitch("disable-component-update");
  // The on-device model installer ignores disable-component-update, so its update server points nowhere.
  command_line->AppendSwitchWithValue("component-updater", "url-source=http://127.0.0.1:9/,disable-pings");
  command_line->AppendSwitch("no-pings");
  command_line->AppendSwitch("disable-domain-reliability");
  command_line->AppendSwitch("disable-sync");
  command_line->AppendSwitch("disable-breakpad");
  // A repeated switch replaces the first one, so keep what CEF turned off because it crashes Chromium's startup.
  // Its exception for custom headers stays out: Plume sends none, and Chromium's check on page requests then holds.
  std::string disabled = kQuietFeatures;
  std::istringstream framework(command_line->GetSwitchValue("disable-features").ToString());
  for (std::string feature; std::getline(framework, feature, ',');) {
    if (!feature.empty() && feature != "KillOnInvalidNavigationHeaders") disabled += "," + feature;
  }
  command_line->AppendSwitchWithValue("disable-features", disabled);
  // Chromium puts off its least urgent work until the first page has loaded, and reading the certificate list is part
  // of it. This lets that work start as soon as Chromium is ready, so the first page needn't wait long for the list.
  std::string enabled = command_line->GetSwitchValue("enable-features").ToString();
  command_line->AppendSwitchWithValue(
      "enable-features", enabled + (enabled.empty() ? "" : ",") +
                             "ImprovedStartupBestEffortDelay:StartupDelayVisibleTabTimeout/0s");
  // Embedded media controls ask through OnShowPermissionPrompt without a frame.
  // Let sites detect that limitation and use getUserMedia with verified native consent. The same goes for the
  // embedded location button and navigator.geolocation.
  command_line->AppendSwitchWithValue("disable-blink-features",
                                      "UserMediaElement,CameraAndMicrophoneElements,GeolocationElement");
  command_line->AppendSwitchWithValue("autoplay-policy", "document-user-activation-required");
  // Route HTTP/proxy 401/407 challenges through CefRequestHandler::GetAuthCredentials instead of Chrome's Views dialog.
  command_line->AppendSwitch("disable-chrome-login-prompt");
  // Chromium otherwise reopens the profile used last, which can be a space, before the engine can apply its rules.
  command_line->AppendSwitchWithValue("profile-directory", kBaseProfile);
  if (!extensions_.empty()) {
    command_line->AppendSwitchWithValue("load-extension", extensions_);
  }
}

CefRefPtr<CefClient> EngineApp::GetDefaultClient() { return WindowRefusal(); }

// MARK: Engine

Engine& Engine::Shared() {
  static Engine* engine = new Engine();
  return *engine;
}

#if defined(PLUME_FIXTURES)
int ExtensionRequestsOutsideSpaces() { return requests_outside_spaces; }
#endif

bool Engine::GuardBaseProfile(const std::string& profiles) {
  auto state = CefPreferenceManager::GetGlobalPreferenceManager();
  auto opened = state ? state->GetPreference("profile.last_used") : nullptr;
  if (!opened || opened->GetType() != VTYPE_STRING || opened->GetString() != kBaseProfile) return false;
  CefRequestContextSettings settings;
  // The root folder itself names the profile Chromium opened at launch.
  CefString(&settings.cache_path) = profiles;
  base_ = CefRequestContext::CreateContext(settings, new ClosedProfile());
  return base_ != nullptr;
}

bool Engine::Listen(const std::string& service, const std::string& client, const std::string& profiles) {
  profiles_ = profiles;
  xpc_rich_error_t error = nullptr;
  listener_ = xpc_listener_create(
      service.c_str(), dispatch_get_main_queue(), XPC_LISTENER_CREATE_INACTIVE,
      ^(xpc_session_t peer) {
        if (session_) {
          // One Plume at a time. A second client is refused rather than sharing pages.
          xpc_listener_reject_peer(peer, "busy");
          return;
        }
        session_ = peer;
        xpc_session_set_incoming_message_handler(peer, ^(xpc_object_t message) {
          Receive(message);
        });
        xpc_session_set_cancel_handler(peer, ^(xpc_rich_error_t) {
          dispatch_async(dispatch_get_main_queue(), ^{
            Quit();
          });
        });
      },
      &error);
  if (!listener_) {
    return false;
  }
  // Only Plume, signed by the same team with its exact identifier, may talk to the engine.
  xpc_peer_requirement_t requirement = xpc_peer_requirement_create_team_identity(client.c_str(), &error);
  if (!requirement) {
    return false;
  }
  xpc_listener_set_peer_requirement(listener_, requirement);
  return xpc_listener_activate(listener_, &error);
}

bool Engine::WaitForPlume() {
  const auto deadline = CFAbsoluteTimeGetCurrent() + kHelloSeconds;
  while (!greeted_ && !left_ && CFAbsoluteTimeGetCurrent() < deadline) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, true);
  }
  return greeted_ && !left_;
}

void Engine::Open() {
  // Inside the message loop, which an early request to quit couldn't end otherwise.
  dispatch_async(dispatch_get_main_queue(), ^{
    open_ = true;
    for (xpc_object_t message : std::exchange(early_, {})) Receive(message);
    if (left_) Quit();
  });
}

void Engine::Send(xpc_object_t message) {
  if (session_ && !quitting_) {
    // A failed send means Plume is gone. The session's cancel handler ends the engine.
    (void)xpc_session_send_message(session_, message);
  }
}

void Engine::Receive(xpc_object_t message) {
  if (xpc_get_type(message) != XPC_TYPE_DICTIONARY || quitting_) {
    return;
  }
  auto operation = ReadString(message, message::kOperation, 32);
  if (!operation) {
    return;
  }
  if (!open_) {
    if (*operation == message::kHello && !greeted_) {
      greeted_ = true;
      approvals_ = ReadBytes(message, "extensions", message::kMaxApprovalBytes).value_or("");
    }
    early_.push_back(message);
    return;
  }
  if (*operation == message::kHello) {
    xpc_object_t reply = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(reply, message::kOperation, message::kHello);
    xpc_dictionary_set_string(reply, "version", CEF_VERSION);
    // What really runs, so Plume never shows a switch that Chromium doesn't follow.
    std::string running, scripting;
    for (const auto& item : extensions_) {
      running += (running.empty() ? "\"" : ",\"") + item.id + "\":\"" + item.digest + "\"";
      if (item.choice.user_scripts) scripting += (scripting.empty() ? "\"" : ",\"") + item.id + "\"";
    }
    const std::string values = "{\"extensions\":{" + running + "},\"userScripts\":[" + scripting + "]}";
    xpc_dictionary_set_data(reply, "values", values.data(), values.size());
    Send(reply);
    return;
  }
  if (*operation == message::kQuit) {
    Quit();
    return;
  }
  if (*operation == message::kRemoveSpace) {
    const bool removed = RemoveSpace(message);
    auto request = ReadString(message, "request", 36);
    if (request && IsSpaceIdentifier(*request)) ErasureReply(*request, removed);
    return;
  }
  if (*operation == message::kEraseCookies) {
    auto request = ReadString(message, "request", 36);
    auto space = ReadString(message, "space", 36);
    auto host = ReadString(message, "host", 253);
    if (!request || !IsSpaceIdentifier(*request)) return;
    if (!space || !IsSpaceIdentifier(*space) || !host || host->empty() ||
        host->find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-") != std::string::npos) {
      return ErasureReply(*request, false);
    }
    const bool memory = xpc_dictionary_get_bool(message, "private");
    if (memory && !contexts_.contains("private:" + *space)) return ErasureReply(*request, false);
    auto& entry = Context(*space, memory);
    if (!entry.initialized) {
      if (entry.pending_cookies.size() >= 16) return ErasureReply(*request, false);
      entry.pending_cookies.emplace_back(*host, *request);
    } else {
      EraseHost(entry.context, *host, *request);
    }
    return;
  }
  if (*operation == message::kProxy) {
    UpdateProxy(message);
    return;
  }
  if (*operation == message::kInstallExtension || *operation == message::kRemoveExtension) {
    auto request = ReadString(message, "request", 36);
    if (!request || !IsSpaceIdentifier(*request)) return;
    ErasureReply(*request, ChangeExtension(message, *operation == message::kInstallExtension));
    return;
  }
  if (*operation == message::kChooseExtension) {
    auto request = ReadString(message, "request", 36);
    if (request && IsSpaceIdentifier(*request)) ErasureReply(*request, ChooseExtension(message));
    return;
  }
  if (*operation == message::kSecurityList) {
    auto request = ReadString(message, "request", 36);
    if (request && IsSpaceIdentifier(*request)) UseSecurityList(*request, message);
    return;
  }
  if (*operation == message::kExtensionReply) {
    AnswerExtension(message);
    return;
  }
  if (*operation == message::kExtensionEvent) {
    WakeExtension(message);
    return;
  }
  auto page = ReadString(message, message::kPage, message::kMaxIdentifierBytes);
  if (!page || !IsIdentifier(*page)) {
    return;
  }
  if (*operation == message::kCreate) {
    Create(*page, message);
    return;
  }
  auto found = pages_.find(*page);
  if (found == pages_.end()) {
    return;
  }
  if (*operation == message::kClose) {
    found->second->Close();
  } else {
    found->second->Receive(*operation, message);
  }
}

void Engine::Create(const std::string& page, xpc_object_t message) {
  if (pages_.count(page) || pages_.size() >= message::kMaxPages) {
    return;
  }
  auto space = ReadString(message, "space", message::kMaxIdentifierBytes);
  auto url = ReadString(message, "url", message::kMaxAddressBytes);
  const int64_t width = xpc_dictionary_get_int64(message, "width");
  const int64_t height = xpc_dictionary_get_int64(message, "height");
  const double scale = xpc_dictionary_get_double(message, "scale");
  if (!space || !IsSpaceIdentifier(*space) || !url || width < 1 || height < 1 || width > message::kMaxViewPoints ||
      height > message::kMaxViewPoints || !(scale >= 1 && scale <= message::kMaxScale)) {
    return;
  }
  const bool is_private = xpc_dictionary_get_bool(message, "private");
  if (xpc_dictionary_get_value(message, "assistantURL") && !is_private) return;
  ContextEntry& entry = Context(*space, is_private);
  CefRefPtr<PageClient> client(new PageClient(page, static_cast<int>(width), static_cast<int>(height), scale,
                                              xpc_dictionary_get_bool(message, "visible"), entry.guard));
  const auto cookie_policy = xpc_dictionary_get_value(message, "blockThirdParty");
  const bool restrict = !cookie_policy || xpc_get_type(cookie_policy) != XPC_TYPE_BOOL ||
                        xpc_bool_get_value(cookie_policy);
  entry.guard->block_third_party.store(restrict, std::memory_order_release);
  ApplyCookiePolicy(entry);
  client->enable_scripts = xpc_dictionary_get_bool(message, "scriptsEnabled");
  client->ReadRate(message);
  client->allow_peers = client->enable_scripts && xpc_dictionary_get_bool(message, "allowPeers");
  client->passkeys = client->enable_scripts && xpc_dictionary_get_bool(message, "passkeys");
  client->location = client->enable_scripts && !is_private && xpc_dictionary_get_bool(message, "location");
  if (xpc_dictionary_get_value(message, "assistantURL")) {
    const auto target = ReadString(message, "assistantURL", message::kMaxAddressBytes);
    CefURLParts parts;
    if (!is_private || client->enable_scripts || !target || !CefParseURL(*target, parts) ||
        CefString(&parts.scheme) != "https" || !CefString(&parts.username).empty() ||
        !CefString(&parts.password).empty()) return;
    client->assistant_url = CefString(&parts.spec).ToString();
    const auto fragment = client->assistant_url->find('#');
    if (fragment != std::string::npos) client->assistant_url->resize(fragment);
  }
  client->allow_previews = !is_private;
  if (xpc_dictionary_get_value(message, "extension")) {
    const auto extension = ReadString(message, "extension", message::kMaxIdentifierBytes);
    if (is_private || !extension || !IsExtensionIdentifier(*extension)) return;
    client->extension = *extension;
    client->fits = xpc_dictionary_get_bool(message, "fits");
    client->allow_previews = client->allow_peers = client->location = false;
  }
  if (is_private) ephemeral_pages_[page] = "private:" + *space;
  pages_[page] = client;
  activity_[page] = message;
  if (!entry.initialized) {
    // Wait until OnRequestContextInitialized has applied proxy preferences before creating the browser.
    entry.waiting.push_back(PendingPage{page, *url, client});
    return;
  }
  if (!client->Start(*url, entry.context)) {
    PageClosed(page);
  }
}

Engine::ContextEntry& Engine::Context(const std::string& space, bool in_memory) {
  const std::string key = (in_memory ? "private:" : "") + space;
  auto found = contexts_.find(key);
  if (found != contexts_.end()) {
    return found->second;
  }
  CefRequestContextSettings settings;
  settings.persist_session_cookies = false;
  if (!in_memory) {
    // Each space keeps its own cookies, storage and cache, as Plume's WebKit data stores do.
    CefString(&settings.cache_path) = profiles_ + "/" + space;
  }
  auto guard = std::make_shared<ProxyGuard>();
  if (!in_memory) guard->space = space;
  CefRefPtr<ProxyContextHandler> handler(new ProxyContextHandler(key, guard));
  CefRefPtr<CefRequestContext> context = CefRequestContext::CreateContext(settings, handler);
  auto [it, _] = contexts_.emplace(key, ContextEntry{context, std::move(guard), false, {}, {}, {}, {}});
  return it->second;
}

void Engine::ContextInitialized(const std::string& key, CefRefPtr<CefRequestContext> context) {
  auto found = contexts_.find(key);
  // CEF may hand back a new wrapper for the same underlying context.
  if (found == contexts_.end() || !context || !found->second.context || !found->second.context->IsSame(context)) {
    return;
  }
  ContextEntry& entry = found->second;
  entry.context = context;
  entry.initialized = true;
  ApplyProxy(key, entry, false);
  ApplyCookiePolicy(entry);
  if (!key.starts_with("private:")) ApplyAccess(context, extensions_);

  for (const auto& [host, request] : entry.pending_cookies) EraseHost(context, host, request);
  entry.pending_cookies.clear();
  auto waiting = std::move(entry.waiting);
  entry.waiting.clear();
  for (auto& pending : waiting) {
    if (quitting_ || pending.client->IsClosing()) {
      PageClosed(pending.page);
      continue;
    }
    if (!pending.client->Start(pending.url, context)) {
      PageClosed(pending.page);
    }
  }
}

void Engine::UpdateProxy(xpc_object_t message) {
  auto space = ReadString(message, "space", message::kMaxIdentifierBytes);
  if (!space || !IsSpaceIdentifier(*space)) {
    return;
  }
  const bool in_memory = xpc_dictionary_get_bool(message, "private");
  const std::string key = (in_memory ? "private:" : "") + *space;
  auto request = ReadString(message, "request", 36);
  if (request && !IsSpaceIdentifier(*request)) request.reset();

  // Start from fail-closed defaults so any malformed field blocks traffic instead of leaking.
  ProxySettings next;
  next.pac_url = kFailClosedPacDataUrl;

  auto mode = ReadString(message, "mode", 32);
  auto webrtc = ReadString(message, "webrtcPolicy", 48);
  auto doh = ReadString(message, "dohMode", 32);
  const int64_t raw_block = xpc_dictionary_get_int64(message, "blockMode");
  const bool pac_mandatory = xpc_dictionary_get_bool(message, "pacMandatory");
  const bool built_in_dns = xpc_dictionary_get_bool(message, "builtInDns");

  if (mode && (*mode == "system" || *mode == "pac_script")) {
    next.mode = *mode;
  }
  if (next.mode == "pac_script") {
    auto pac = ReadString(message, "pacUrl", message::kMaxPacBytes);
    if (pac && pac->rfind(kPacDataPrefix, 0) == 0 && pac_mandatory) {
      next.pac_url = std::move(*pac);
      next.pac_mandatory = true;
      if (raw_block >= ProxyGuard::kNormal && raw_block <= ProxyGuard::kBlockAll) {
        next.block_mode = static_cast<int>(raw_block);
      } else {
        next.block_mode = ProxyGuard::kBlockAll;
      }
    } else {
      // Malformed PAC URL or non-mandatory PAC: fail closed.
      next.pac_url = kFailClosedPacDataUrl;
      next.pac_mandatory = true;
      next.block_mode = ProxyGuard::kBlockAll;
    }
  } else {
    next.pac_url.clear();
    next.pac_mandatory = false;
    next.block_mode =
        (raw_block >= ProxyGuard::kNormal && raw_block <= ProxyGuard::kBlockAll)
            ? static_cast<int>(raw_block)
            : ProxyGuard::kBlockAll;
  }

  if (webrtc && (*webrtc == "disable_non_proxied_udp" || *webrtc == "default")) {
    next.webrtc_policy = *webrtc;
  }
  if (doh && (*doh == "off" || *doh == "automatic")) {
    next.doh_mode = *doh;
  }
  next.built_in_dns = built_in_dns;
  if (auto paths = ReadPaths(xpc_dictionary_get_value(message, "paths"))) {
    next.paths = std::move(*paths);
  } else {
    next.block_mode = ProxyGuard::kBlockAll;
  }

  // Optional in-memory credentials for authenticated proxy endpoints (never persisted).
  xpc_object_t creds = xpc_dictionary_get_value(message, "credentials");
  if (creds && xpc_get_type(creds) == XPC_TYPE_ARRAY) {
    const size_t count = std::min(xpc_array_get_count(creds), message::kMaxCredentials);
    for (size_t i = 0; i < count; ++i) {
      xpc_object_t item = xpc_array_get_value(creds, i);
      if (!item || xpc_get_type(item) != XPC_TYPE_DICTIONARY) {
        continue;
      }
      auto host = ReadString(item, "host", message::kMaxCredentialBytes);
      auto user = ReadString(item, "username", message::kMaxCredentialBytes);
      auto pass = ReadString(item, "password", message::kMaxCredentialBytes);
      const int64_t port = xpc_dictionary_get_int64(item, "port");
      if (host && !host->empty() && port >= 1 && port <= 65535 && user && pass) {
        std::string auth_key = LowerASCII(*host) + ":" + std::to_string(port);
        next.credentials[std::move(auth_key)] = {*user, *pass};
      }
    }
  }

  const auto existing = proxy_settings_.find(key);
  const bool unchanged = existing != proxy_settings_.end() && existing->second == next;
  const bool credentials_changed = existing == proxy_settings_.end() || existing->second.credentials != next.credentials;
  auto found = contexts_.find(key);
  const bool live = found != contexts_.end() && found->second.initialized;
  if (!unchanged) {
    proxy_settings_.erase(key);
    proxy_settings_.emplace(key, std::move(next));
    if (live) {
      ApplyProxy(key, found->second, credentials_changed);
    } else {
      ApplyGlobalDnsPreferences();
    }
  }
  if (!request) return;
  // Connections that are open but idle would otherwise carry the next requests along the old route.
  if (live) {
    found->second.context->CloseAllConnections(new ConnectionsClosed(*request));
  } else {
    ErasureReply(*request, true);
  }
}

void Engine::ApplyProxy(const std::string& key, ContextEntry& entry, bool clear_auth_cache) {
  ProxySettings closed;
  auto found = proxy_settings_.find(key);
  const auto& settings = found == proxy_settings_.end() ? closed : found->second;

  if (entry.guard) {
    entry.guard->ready.store(false, std::memory_order_release);
    std::lock_guard<std::mutex> lock(entry.guard->auth_mutex);
    entry.guard->credentials.clear();
    entry.guard->credentials = settings.credentials;
  }
  if (entry.guard) {
    std::lock_guard<std::mutex> lock(entry.guard->path_mutex);
    entry.guard->paths = settings.paths.empty() ? nullptr
                                                : std::make_shared<const std::vector<PathRule>>(settings.paths);
    entry.guard->has_paths.store(!settings.paths.empty(), std::memory_order_release);
  }

  bool proxy_ok = false;
  if (entry.context) {
    CefRefPtr<CefDictionaryValue> proxy_dict = CefDictionaryValue::Create();
    proxy_dict->SetString("mode", settings.mode);
    if (settings.mode == "pac_script") {
      proxy_dict->SetString("pac_url", settings.pac_url.empty() ? kFailClosedPacDataUrl : settings.pac_url);
      proxy_dict->SetBool("pac_mandatory", true);
    }
    CefRefPtr<CefValue> proxy_val = CefValue::Create();
    proxy_val->SetDictionary(proxy_dict);
    CefString error;
    proxy_ok = entry.context->SetPreference("proxy", proxy_val, error);
    auto effective_proxy = entry.context->GetPreference("proxy");
    proxy_ok = proxy_ok && effective_proxy && effective_proxy->IsEqual(proxy_val);

    CefRefPtr<CefValue> webrtc_val = CefValue::Create();
    webrtc_val->SetString(settings.webrtc_policy);
    CefString webrtc_error;
    const bool applied = entry.context->SetPreference("webrtc.ip_handling_policy", webrtc_val, webrtc_error);
    if (settings.Protects() || settings.webrtc_policy != "default") {
      auto policy = entry.context->GetPreference("webrtc.ip_handling_policy");
      proxy_ok = proxy_ok && applied && policy && policy->IsEqual(webrtc_val) &&
                 settings.webrtc_policy == "disable_non_proxied_udp";
    }

    // Chromium looks up the names of links before anyone opens them. 2 stops that.
    CefRefPtr<CefValue> prediction = CefValue::Create();
    prediction->SetInt(2);
    CefString prediction_error;
    if (settings.Protects()) {
      const bool quiet = entry.context->SetPreference("net.network_prediction_options", prediction, prediction_error);
      auto effective = entry.context->GetPreference("net.network_prediction_options");
      proxy_ok = proxy_ok && quiet && effective && effective->IsEqual(prediction);
    } else {
      entry.context->SetPreference("net.network_prediction_options", nullptr, prediction_error);
    }

    if (clear_auth_cache) {
      entry.context->ClearHttpAuthCredentials(nullptr);
    }
  }

  const bool dns_ok = ApplyGlobalDnsPreferences();
  proxy_ok = proxy_ok && (dns_ok || !settings.Protects());

  if (entry.guard) {
    const int effective_block = proxy_ok ? settings.block_mode : ProxyGuard::kBlockAll;
    entry.guard->block_mode.store(effective_block, std::memory_order_release);
    entry.guard->ready.store(true, std::memory_order_release);
  }
}

void Engine::ApplyCookiePolicy(ContextEntry& entry) {
  if (!entry.initialized || !entry.context || !entry.guard) return;
  // Chromium's CookieControlsMode: 0 allows third-party cookies, 1 blocks them in every context.
  constexpr int kAllowThirdParty = 0;
  constexpr int kBlockThirdParty = 1;
  const bool block = entry.guard->block_third_party.load(std::memory_order_acquire);
  // Use the exact-host filter until Chromium confirms the new choice, so a failure never relaxes blocking.
  entry.guard->site_cookies.store(false, std::memory_order_release);
  auto apply = [&](const char* key, CefRefPtr<CefValue> value) {
    auto effective = entry.context->GetPreference(key);
    if (effective && effective->IsEqual(value)) return true;
    CefString error;
    if (!entry.context->CanSetPreference(key) || !entry.context->SetPreference(key, value, error)) return false;
    effective = entry.context->GetPreference(key);
    return effective && effective->IsEqual(value);
  };
  // Related Website Sets would let a declared group of sites share cookies without asking.
  auto related = CefValue::Create();
  related->SetBool(false);
  auto mode = CefValue::Create();
  mode->SetInt(block ? kBlockThirdParty : kAllowThirdParty);
  const bool verified = apply("privacy_sandbox.first_party_sets_enabled", related) &&
                        apply("profile.cookie_controls_mode", mode);
  entry.guard->site_cookies.store(block && verified, std::memory_order_release);
}

bool Engine::ApplyGlobalDnsPreferences() {
  auto global = CefPreferenceManager::GetGlobalPreferenceManager();
  const bool protect = std::any_of(proxy_settings_.begin(), proxy_settings_.end(), [](const auto& item) {
    const auto& settings = item.second;
    return settings.Protects() || settings.doh_mode == "off" || !settings.built_in_dns;
  });
  auto apply = [&](const char* key, CefRefPtr<CefValue> value) {
    if (!global) return false;
    auto effective = global->GetPreference(key);
    if (effective && effective->IsEqual(value)) return true;
    CefString error;
    if (!global->CanSetPreference(key) || !global->SetPreference(key, value, error)) return false;
    effective = global->GetPreference(key);
    return effective && effective->IsEqual(value);
  };
  auto doh = CefValue::Create();
  doh->SetString(protect ? "off" : "automatic");
  auto client = CefValue::Create();
  client->SetBool(!protect);
  const bool doh_ok = apply("dns_over_https.mode", doh);
  const bool client_ok = apply("async_dns.enabled", client);
  if (protect && (!doh_ok || !client_ok)) {
    for (const auto& [key, entry] : contexts_) {
      const auto settings = proxy_settings_.find(key);
      if (entry.guard && (settings == proxy_settings_.end() || settings->second.Protects())) {
        entry.guard->block_mode.store(ProxyGuard::kBlockAll, std::memory_order_release);
      }
    }
    return false;
  }
  return true;
}

bool Engine::RemoveSpace(xpc_object_t message) {
  auto space = ReadString(message, "space", message::kMaxIdentifierBytes);
  if (!space || !IsSpaceIdentifier(*space)) return false;
  const auto directory = profiles_ + "/.removed";
  if (mkdir(directory.c_str(), 0700) != 0 && errno != EEXIST) return false;
  const int parent = open(directory.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (parent < 0) return false;
  const int marker = openat(parent, space->c_str(), O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC | O_WRONLY, 0600);
  if (marker >= 0) close(marker);
  bool removed = false;
  if ((marker >= 0 || errno == EEXIST) && !contexts_.count(*space)) {
    std::error_code error;
    std::filesystem::remove_all(profiles_ + "/" + *space, error);
    if (!error && !std::filesystem::exists(profiles_ + "/" + *space, error) && !error) {
      removed = unlinkat(parent, space->c_str(), 0) == 0;
    }
  }
  close(parent);
  return removed;
}

// MARK: Store extensions

void Engine::UseSecurityList(const std::string& request, xpc_object_t message) {
  const auto list = ReadBytes(message, "list", message::kMaxSecurityListBytes);
  if (!list) return ErasureReply(request, false);
  // Chromium reads the file later, so a newer list replaces the file instead of changing its bytes.
  const auto path = std::filesystem::path(profiles_) / "SecurityList";
  const auto partial = std::filesystem::path(profiles_) / "SecurityList.partial";
  unlink(partial.c_str());
  const int file = open(partial.c_str(), O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC | O_WRONLY, 0600);
  if (file < 0) return ErasureReply(request, false);
  const bool written = write(file, list->data(), list->size()) == static_cast<ssize_t>(list->size());
  close(file);
  if (written && rename(partial.c_str(), path.c_str()) == 0) {
    CefLoadCRLSetsFile(path.string());
    // CEF doesn't say when Chromium has read the list. The same steps, started later, end after it.
    CefPostTask(TID_FILE_USER_VISIBLE, base::BindOnce(&AfterSecurityList, path.string(), request, 2));
  } else {
    unlink(partial.c_str());
    ErasureReply(request, false);
  }
}

bool Engine::ChangeExtension(xpc_object_t message, bool install) {
  const auto extension = ReadString(message, "extension", message::kMaxIdentifierBytes);
  if (!extension || !IsExtensionIdentifier(*extension)) return false;
  ExtensionFiles files(profiles_);
  if (!install) return files.Discard(*extension);
  const auto folder = StagingObject(xpc_dictionary_get_value(message, message::kDirectory), true);
  return folder && folder->filename() == "Files" &&
         folder->parent_path().filename().string().starts_with("PlumeExtension-") &&
         files.Stage(*extension, folder->string());
}

bool Engine::ChooseExtension(xpc_object_t message) {
  const auto extension = ReadString(message, "extension", message::kMaxIdentifierBytes);
  const auto body = ReadBytes(message, "choice", message::kMaxExtensionBytes);
  const auto choice = body ? ParseChoice(*body) : std::nullopt;
  if (!extension || !IsExtensionIdentifier(*extension) || !choice) return false;
  // Open profiles save this for the next start, when Plume names the choice again. Running files don't change.
  auto next = extensions_;
  std::erase_if(next, [&](const auto& item) { return item.id == *extension; });
  if (choice->enabled) next.push_back({*extension, {}, {}, *choice});
  for (const auto& [key, entry] : contexts_) {
    if (entry.initialized && !key.starts_with("private:")) ApplyAccess(entry.context, next);
  }
  return true;
}

void Engine::Ask(CefRefPtr<ExtensionCall> call) {
  if (quitting_ || !session_ || calls_.size() >= message::kMaxExtensionCalls) {
    call->Answer(R"({"error":"Plume is busy."})");
    return;
  }
  const int64_t id = ++last_call_;
  calls_[id] = call;
  auto message = xpc_dictionary_create_empty();
  xpc_dictionary_set_string(message, message::kOperation, message::kExtensionCall);
  xpc_dictionary_set_int64(message, "id", id);
  xpc_dictionary_set_string(message, "space", call->space.c_str());
  xpc_dictionary_set_string(message, "extension", call->extension.c_str());
  xpc_dictionary_set_string(message, "method", call->method.c_str());
  // A question to the person needs their own click or key first. An extension's frame inside a website doesn't count.
  const bool used = std::any_of(pages_.begin(), pages_.end(), [&](const auto& item) {
    return item.second->JustUsed(call->browser, call->extension);
  });
  xpc_dictionary_set_bool(message, "page", used);
  const std::string& values = call->values.empty() ? "[]" : call->values;
  xpc_dictionary_set_data(message, "values", values.data(), values.size());
  Send(message);
}

void Engine::Forget(CefRefPtr<ExtensionCall> call) {
  std::erase_if(calls_, [&](const auto& item) { return item.second == call; });
}

void Engine::AnswerExtension(xpc_object_t message) {
  auto call = calls_.extract(xpc_dictionary_get_int64(message, "id"));
  if (call.empty()) return;
  auto body = ReadBytes(message, "body", message::kMaxExtensionReplyBytes);
  call.mapped()->Answer(body ? std::move(*body) : R"({"error":"Plume couldn't do this."})");
}

void Engine::WakeExtension(xpc_object_t message) {
  const auto space = ReadString(message, "space", 36);
  const auto extension = ReadString(message, "extension", message::kMaxIdentifierBytes);
  const auto body = ReadBytes(message, "body", message::kMaxExtensionBytes);
  if (!space || !extension || !IsExtensionIdentifier(*extension) || !body) return;
  const auto entry = contexts_.find(*space);
  if (entry == contexts_.end() || !entry->second.initialized) return;
  auto& events = entry->second.events;
  if (!events || !events->Usable()) {
    // Any open page of this profile can carry the events. A new one takes over when it closes.
    events = nullptr;
    for (const auto& [_, page] : pages_) {
      if (auto browser = page->BrowserIn(*space)) {
        CefRefPtr<WorkerEvents> channel(new WorkerEvents(browser));
        if (channel->Start()) events = channel;
        break;
      }
    }
  }
  if (events) events->Send(*extension, *body);
}

void Engine::LiveMicrophone(const std::string& page, const std::string& origin, bool active) {
  const auto space = ephemeral_pages_.find(page);
  if (space == ephemeral_pages_.end() || !origin.starts_with("https://")) return;
  auto entry = contexts_.find(space->second);
  if (entry == contexts_.end()) return;
  auto context = entry->second.context;
  if (!context || context->IsGlobal() || !context->GetCachePath().empty()) return;

  // Scope the permission to one origin. Each live document holds one reference.
  constexpr auto mic = CEF_CONTENT_SETTING_TYPE_MEDIASTREAM_MIC;
  auto& uses = entry->second.microphones;
  auto found = uses.find(origin);
  if (!active) {
    if (found == uses.end() || !found->second.owners.erase(page) || !found->second.owners.empty()) return;
    const auto restore = found->second.restore;
    uses.erase(found);
    if (context->GetContentSetting(origin, origin, mic) == CEF_CONTENT_SETTING_VALUE_ALLOW) {
      context->SetContentSetting(origin, origin, mic, restore);
    }
    return;
  }
  if (found != uses.end()) {
    found->second.owners.insert(page);
    return;
  }
  if (context->GetContentSetting({}, {}, mic) != CEF_CONTENT_SETTING_VALUE_ASK) return;
  const auto previous = context->GetContentSetting(origin, origin, mic);
  if (previous != CEF_CONTENT_SETTING_VALUE_ASK && previous != CEF_CONTENT_SETTING_VALUE_BLOCK) return;
  const auto restore = previous == CEF_CONTENT_SETTING_VALUE_ASK ? CEF_CONTENT_SETTING_VALUE_DEFAULT : previous;
  uses.emplace(origin, MicrophoneUse{restore, {page}});
  context->SetContentSetting(origin, origin, mic, CEF_CONTENT_SETTING_VALUE_ALLOW);
}

void Engine::PageClosed(const std::string& page) {
  pages_.erase(page);
  activity_.erase(page);
  if (auto node = ephemeral_pages_.extract(page); !node.empty()) {
    const auto& key = node.mapped();
    if (std::none_of(ephemeral_pages_.begin(), ephemeral_pages_.end(),
                     [&](const auto& other) { return other.second == key; })) {
      contexts_.erase(key);
      proxy_settings_.erase(key);
      ApplyGlobalDnsPreferences();
    }
  }
  if (!quitting_) {
    xpc_object_t message = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(message, message::kOperation, message::kClosed);
    xpc_dictionary_set_string(message, message::kPage, page.c_str());
    Send(message);
  }
  if (closing_ && pages_.empty()) {
    CefQuitMessageLoop();
  }
}

void Engine::ReleaseContexts() {
  contexts_.clear();
  base_ = nullptr;
}

void Engine::Quit() {
  if (!open_) {
    left_ = true;
    return;
  }
  if (quitting_) {
    return;
  }
  quitting_ = true;
  // Wipe all in-memory proxy credentials immediately on shutdown.
  proxy_settings_.clear();
  for (auto& [_, entry] : contexts_) {
    if (entry.guard) {
      std::lock_guard<std::mutex> lock(entry.guard->auth_mutex);
      entry.guard->credentials.clear();
    }
  }
  // Chromium writes cookie changes to disk in batches. Write them now, before closing any page: Plume
  // waits for this process to exit, and launchd stops the service as soon as Plume is gone. Sites that
  // rotate sign-in cookies, such as Google, sign out after an older copy comes back.
  for (auto& [_, entry] : contexts_) {
    if (!entry.initialized || !entry.context) continue;
    const auto manager = entry.context->GetCookieManager(nullptr);
    if (manager && manager->FlushStore(new CookieSave())) ++unsaved_profiles_;
  }
  if (unsaved_profiles_ == 0) {
    ClosePages();
    return;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kCookieSaveSeconds * static_cast<int64_t>(NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   Engine::Shared().ClosePages();
                 });
}

void Engine::CookiesSaved() {
  if (unsaved_profiles_ > 0 && --unsaved_profiles_ == 0) ClosePages();
}

void Engine::ClosePages() {
  if (!quitting_ || closing_) {
    return;
  }
  closing_ = true;
  if (pages_.empty()) {
    CefQuitMessageLoop();
    return;
  }
  // Closing a page can finish synchronously and change the map, so work on a copy.
  for (auto& [_, entry] : contexts_) {
    entry.waiting.clear();
  }
  auto pages = pages_;
  for (auto& entry : pages) {
    entry.second->Close();
  }
}

}  // namespace plume
