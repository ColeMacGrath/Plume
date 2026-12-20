#include "Engine.h"

#include <dispatch/dispatch.h>

#include <filesystem>

#include "Messages.h"
#include "PageClient.h"
#include "include/cef_parser.h"
#include "include/cef_preference.h"
#include "include/cef_values.h"
#include "include/cef_version.h"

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
    "AimServerRequestOnStartupEnabled,OnDeviceModelBackgroundDownload";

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
  if (host == "localhost" || host == "::1") {
    return true;
  }
  if (host.size() > 10 && host.compare(host.size() - 10, 10, ".localhost") == 0) {
    return true;
  }
  if (host.compare(0, 4, "127.") == 0) {
    return true;
  }
  return false;
}

class ContextResourceHandler : public CefResourceRequestHandler {
 public:
  explicit ContextResourceHandler(std::shared_ptr<ProxyGuard> guard) : guard_(std::move(guard)) {}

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
    return resource_handler_;
  }

 private:
  const std::string key_;
  std::shared_ptr<ProxyGuard> guard_;
  CefRefPtr<ContextResourceHandler> resource_handler_;
  IMPLEMENT_REFCOUNTING(ProxyContextHandler);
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
  return false;
}

// MARK: Chromium switches

EngineApp::EngineApp(std::string extensions) : extensions_(std::move(extensions)) {}

void EngineApp::OnBeforeCommandLineProcessing(const CefString& process_type,
                                              CefRefPtr<CefCommandLine> command_line) {
  if (!process_type.empty()) {
    return;
  }
  command_line->AppendSwitch("disable-background-networking");
  command_line->AppendSwitch("disable-component-update");
  // The on-device model installer ignores disable-component-update, so its update server points nowhere.
  command_line->AppendSwitchWithValue("component-updater", "url-source=http://127.0.0.1:9/,disable-pings");
  command_line->AppendSwitch("no-pings");
  command_line->AppendSwitch("disable-domain-reliability");
  command_line->AppendSwitch("disable-sync");
  command_line->AppendSwitch("disable-breakpad");
  command_line->AppendSwitchWithValue("disable-features", kQuietFeatures);
  command_line->AppendSwitchWithValue("autoplay-policy", "document-user-activation-required");
  // Route HTTP/proxy 401/407 challenges through CefRequestHandler::GetAuthCredentials instead of Chrome's Views dialog.
  command_line->AppendSwitch("disable-chrome-login-prompt");
  if (!extensions_.empty()) {
    command_line->AppendSwitchWithValue("load-extension", extensions_);
  }
}

// MARK: Engine

Engine& Engine::Shared() {
  static Engine* engine = new Engine();
  return *engine;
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
  if (*operation == message::kHello) {
    xpc_object_t reply = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(reply, message::kOperation, message::kHello);
    xpc_dictionary_set_string(reply, "version", CEF_VERSION);
    Send(reply);
    return;
  }
  if (*operation == message::kQuit) {
    Quit();
    return;
  }
  if (*operation == message::kRemoveSpace) {
    RemoveSpace(message);
    return;
  }
  if (*operation == message::kProxy) {
    UpdateProxy(message);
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
  if (!space || !IsIdentifier(*space) || !url || width < 1 || height < 1 || width > message::kMaxViewPoints ||
      height > message::kMaxViewPoints || !(scale >= 1 && scale <= message::kMaxScale)) {
    return;
  }
  const bool is_private = xpc_dictionary_get_bool(message, "private");
  ContextEntry& entry = Context(*space, is_private);
  CefRefPtr<PageClient> client(new PageClient(page, static_cast<int>(width), static_cast<int>(height), scale,
                                              xpc_dictionary_get_bool(message, "visible"), entry.guard));
  client->enable_scripts = xpc_dictionary_get_bool(message, "scriptsEnabled");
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
  pages_[page] = client;
  if (!entry.initialized) {
    // Wait until OnRequestContextInitialized has applied proxy preferences before creating the browser.
    entry.waiting.push_back(PendingPage{page, *url, client});
    return;
  }
  if (!client->Start(*url, entry.context)) {
    pages_.erase(page);
    xpc_object_t failed = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(failed, message::kOperation, message::kClosed);
    xpc_dictionary_set_string(failed, message::kPage, page.c_str());
    Send(failed);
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
  CefRefPtr<ProxyContextHandler> handler(new ProxyContextHandler(key, guard));
  CefRefPtr<CefRequestContext> context = CefRequestContext::CreateContext(settings, handler);
  auto [it, _] = contexts_.emplace(key, ContextEntry{context, std::move(guard), false, {}});
  return it->second;
}

void Engine::ContextInitialized(const std::string& key, CefRefPtr<CefRequestContext> context) {
  auto found = contexts_.find(key);
  if (found == contexts_.end()) {
    return;
  }
  ContextEntry& entry = found->second;
  entry.context = context;
  entry.initialized = true;
  ApplyProxy(key, entry, false);

  auto waiting = std::move(entry.waiting);
  entry.waiting.clear();
  for (auto& pending : waiting) {
    if (quitting_ || pending.client->IsClosing()) {
      PageClosed(pending.page);
      continue;
    }
    if (!pending.client->Start(pending.url, entry.context)) {
      pages_.erase(pending.page);
      xpc_object_t failed = xpc_dictionary_create_empty();
      xpc_dictionary_set_string(failed, message::kOperation, message::kClosed);
      xpc_dictionary_set_string(failed, message::kPage, pending.page.c_str());
      Send(failed);
    }
  }
}

void Engine::UpdateProxy(xpc_object_t message) {
  auto space = ReadString(message, "space", message::kMaxIdentifierBytes);
  if (!space || !IsIdentifier(*space)) {
    return;
  }
  const bool in_memory = xpc_dictionary_get_bool(message, "private");
  const std::string key = (in_memory ? "private:" : "") + *space;

  // Start from fail-closed defaults so any malformed field blocks traffic instead of leaking.
  ProxySettings next;
  next.pac_url = kFailClosedPacDataUrl;

  auto mode = ReadString(message, "mode", 32);
  auto webrtc = ReadString(message, "webrtcPolicy", 48);
  auto doh = ReadString(message, "dohMode", 32);
  const int64_t raw_block = xpc_dictionary_get_int64(message, "blockMode");
  const bool pac_mandatory = xpc_dictionary_get_bool(message, "pacMandatory");
  const bool built_in_dns = xpc_dictionary_get_bool(message, "builtInDns");

  if (mode && (*mode == "direct" || *mode == "pac_script")) {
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
  if (unchanged) {
    return;
  }
  proxy_settings_[key] = std::move(next);

  auto found = contexts_.find(key);
  if (found != contexts_.end() && found->second.initialized) {
    ApplyProxy(key, found->second, credentials_changed);
  } else {
    ApplyGlobalDnsPreferences();
  }
}

void Engine::ApplyProxy(const std::string& key, ContextEntry& entry, bool clear_auth_cache) {
  ProxySettings settings;
  settings.pac_url = kFailClosedPacDataUrl;
  if (auto found = proxy_settings_.find(key); found != proxy_settings_.end()) {
    settings = found->second;
  }

  if (entry.guard) {
    std::lock_guard<std::mutex> lock(entry.guard->auth_mutex);
    entry.guard->credentials = settings.credentials;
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

    CefRefPtr<CefValue> webrtc_val = CefValue::Create();
    webrtc_val->SetString(settings.webrtc_policy);
    CefString webrtc_error;
    (void)entry.context->SetPreference("webrtc.ip_handling_policy", webrtc_val, webrtc_error);

    if (clear_auth_cache) {
      entry.context->ClearHttpAuthCredentials(nullptr);
    }
  }

  ApplyGlobalDnsPreferences();

  if (entry.guard) {
    const int effective_block =
        (!proxy_ok && (settings.mode != "direct" || settings.block_mode != ProxyGuard::kNormal))
            ? ProxyGuard::kBlockAll
            : settings.block_mode;
    entry.guard->block_mode.store(effective_block, std::memory_order_release);
    entry.guard->ready.store(true, std::memory_order_release);
  }
}

void Engine::ApplyGlobalDnsPreferences() {
  CefRefPtr<CefPreferenceManager> global = CefPreferenceManager::GetGlobalPreferenceManager();
  if (!global) {
    return;
  }
  bool protect_dns = false;
  for (const auto& [_, settings] : proxy_settings_) {
    if (settings.mode != "direct" || settings.block_mode != ProxyGuard::kNormal || settings.doh_mode == "off" ||
        !settings.built_in_dns) {
      protect_dns = true;
      break;
    }
  }
  CefString error;
  if (global->CanSetPreference("dns_over_https.mode")) {
    CefRefPtr<CefValue> doh_val = CefValue::Create();
    doh_val->SetString(protect_dns ? "off" : "automatic");
    (void)global->SetPreference("dns_over_https.mode", doh_val, error);
  }
  if (global->CanSetPreference("async_dns.enabled")) {
    CefRefPtr<CefValue> dns_val = CefValue::Create();
    dns_val->SetBool(!protect_dns);
    (void)global->SetPreference("async_dns.enabled", dns_val, error);
  }
}

void Engine::RemoveSpace(xpc_object_t message) {
  auto space = ReadString(message, "space", message::kMaxIdentifierBytes);
  if (!space || !IsIdentifier(*space) || contexts_.count(*space)) {
    // A space whose profile is open this session is removed the next time the engine starts.
    if (space && IsIdentifier(*space)) {
      std::error_code ignored;
      std::filesystem::create_directories(profiles_ + "/.removed", ignored);
      FILE* marker = fopen((profiles_ + "/.removed/" + *space).c_str(), "w");
      if (marker) {
        fclose(marker);
      }
    }
    return;
  }
  std::error_code ignored;
  std::filesystem::remove_all(profiles_ + "/" + *space, ignored);
}

void Engine::PageClosed(const std::string& page) {
  pages_.erase(page);
  if (!quitting_) {
    xpc_object_t message = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(message, message::kOperation, message::kClosed);
    xpc_dictionary_set_string(message, message::kPage, page.c_str());
    Send(message);
  }
  if (quitting_ && pages_.empty()) {
    CefQuitMessageLoop();
  }
}

void Engine::ReleaseContexts() {
  contexts_.clear();
}

void Engine::Quit() {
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
