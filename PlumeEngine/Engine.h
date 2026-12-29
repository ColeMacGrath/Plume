// The engine process: one XPC session with Plume, one Chromium profile per space and the open pages.
//
// Everything here runs on the main thread, which is also CEF's UI thread on macOS.

#ifndef PLUME_ENGINE_ENGINE_H_
#define PLUME_ENGINE_ENGINE_H_

#ifdef __cplusplus

#include <xpc/xpc.h>
#include <uuid/uuid.h>

#include <atomic>
#include <filesystem>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "Extensions.h"
#include "include/cef_app.h"
#include "include/cef_request_context.h"
#include "include/cef_request_context_handler.h"
#include "include/cef_resource_request_handler.h"

namespace plume {

class PageClient;

/// Only canonical space UUIDs may name profile directories or removal markers.
inline bool IsSpaceIdentifier(const std::string& value) {
  uuid_t identifier;
  uuid_string_t canonical;
  if (value.size() != 36 || uuid_parse(value.c_str(), identifier) != 0) return false;
  uuid_unparse_upper(identifier, canonical);
  return value == canonical;
}

/// Clears the owned bytes of proxy credentials when the context releases them.
struct ProxySecret {
  std::string username;
  std::string password;

  bool operator==(const ProxySecret&) const = default;
  ~ProxySecret() {
    for (volatile char& byte : username) byte = 0;
    for (volatile char& byte : password) byte = 0;
  }
};

/// One rule about a path. Chromium never tells a proxy script the path, so the engine checks these itself.
struct PathRule {
  enum Verdict {
    /// Cancel the request.
    kBlock,
    /// Cancel it unless a routed rule covers its host, because the script can't choose its proxy yet.
    kNeedsRoute,
    /// The script already knows where this host and its subdomains go.
    kRouted,
  };
  Verdict verdict = kBlock;
  /// The website, or empty for all of them.
  std::string host;
  /// Text that the path contains, or empty for all of them.
  std::string path;

  bool operator==(const PathRule&) const = default;
};

/// IO-thread-safe proxy kill-switch state shared between a request context and its pages.
struct ProxyGuard {
  /// The saved profile, or empty for a memory-only one. Set before the guard is shared and never changed.
  std::string space;
  // Shared by pages of this context. Only accessed on CEF's UI thread.
  std::set<std::string> script_blocks;
  bool block_scripts = true;
  enum BlockMode : int {
    kNormal = 0,
    kBlockNonLoopback = 1,
    kBlockAll = 2,
  };

  /// Active fail-closed block mode checked on Chromium's IO thread before any socket opens.
  std::atomic<int> block_mode{kBlockAll};
  /// Becomes true only after proxy preferences have been applied to the CefRequestContext.
  std::atomic<bool> ready{false};
  std::atomic<bool> block_third_party{true};
  /// True only while Chromium's own third-party cookie blocking is verified on for this context. Chromium
  /// compares sites, so a page's subdomains keep their cookies, and it also covers cookies scripts read and
  /// write. At any other moment while blocking is wanted, the stricter exact-host filter applies instead.
  std::atomic<bool> site_cookies{false};
  /// Protects in-memory proxy credentials read on the IO thread during GetAuthCredentials.
  std::mutex auth_mutex;
  /// Lowercase "host:port" -> (username, password). Kept strictly in RAM and wiped on update or quit.
  std::map<std::string, ProxySecret> credentials;
  /// Whether there are path rules, so a request without them never waits for the lock.
  std::atomic<bool> has_paths{false};
  /// Protects the list below. The list itself never changes, a new one replaces it.
  mutable std::mutex path_mutex;
  std::shared_ptr<const std::vector<PathRule>> paths;
};

/// Provides the same cookie gate for page requests and context workers.
CefRefPtr<CefCookieAccessFilter> CookieFilter(const std::shared_ptr<ProxyGuard>& guard);

/// Applies the small built-in tracker list even when an extension cannot run in memory-only browsing.
bool IsStarterTracker(CefRefPtr<CefRequest> request);

/// Returns true when the IO thread must immediately cancel a request to enforce the proxy kill switch.
bool ShouldCancelForProxy(const CefString& url, const ProxyGuard& guard);

/// Validated proxy settings for one Chromium request context, defaulting to fail-closed.
struct ProxySettings {
  std::string mode = "pac_script";
  std::string pac_url;
  bool pac_mandatory = true;
  std::string webrtc_policy = "disable_non_proxied_udp";
  std::string doh_mode = "off";
  bool built_in_dns = false;
  int block_mode = ProxyGuard::kBlockAll;
  std::map<std::string, ProxySecret> credentials;
  std::vector<PathRule> paths;

  /// Whether Chromium may do more than follow the Mac's own settings.
  bool Protects() const { return mode == "pac_script" || block_mode != ProxyGuard::kNormal; }

  bool operator==(const ProxySettings& other) const = default;
};

/// Reads a bounded UTF-8 string from a message, or nothing when it is missing or too long.
std::optional<std::string> ReadString(xpc_object_t message, const char* key, size_t limit);

/// Resolves a descriptor from Plume to its path, or nothing when anyone else could have changed the file.
std::optional<std::filesystem::path> StagingObject(xpc_object_t object, bool directory);

/// Chromium switches, the default client and the process-wide settings.
class EngineApp : public CefApp, public CefBrowserProcessHandler {
 public:
  explicit EngineApp(std::string extensions);

  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }
  void OnBeforeCommandLineProcessing(const CefString& process_type,
                                     CefRefPtr<CefCommandLine> command_line) override;
  /// Handles windows Chromium opens by itself, which only an extension can cause here.
  CefRefPtr<CefClient> GetDefaultClient() override;

 private:
  const std::string extensions_;
  IMPLEMENT_REFCOUNTING(EngineApp);
};

#if defined(PLUME_FIXTURES)
/// How often an extension asked for anything in Chromium's own profile, for the test that expects none.
int ExtensionRequestsOutsideSpaces();
#endif

class Engine {
 public:
  static Engine& Shared();

  /// Names the extensions that Chromium loads in this run. Call it once, before Chromium starts.
  void UseExtensions(std::vector<ActiveExtension> extensions) { extensions_ = std::move(extensions); }

  /// Cancels every request in the profile Chromium opens for itself, because no page or space uses it.
  ///
  /// `CloseBaseProfile` already keeps extensions out. This still holds if a later Chromium ignores that.
  /// Call it right after Chromium starts, before its message loop runs. Returns false when Chromium opened a space
  /// by itself, where extensions would already run without the space's rules.
  bool GuardBaseProfile(const std::string& profiles);

  /// Starts listening for Plume. Returns false when the listener can't be created.
  bool Listen(const std::string& service, const std::string& client, const std::string& profiles);

  /// Waits, before Chromium starts, until Plume has named the extensions it verified.
  ///
  /// Everything else Plume sends is kept for `Open`. Returns false when Plume never says hello or leaves.
  bool WaitForPlume();

  /// The extensions Plume named while the engine waited.
  std::vector<ApprovedExtension> Approved() const { return ParseApprovals(approvals_); }

  /// Handles what Plume sent so far and everything from now on. Call it once Chromium runs.
  void Open();

  /// Sends a message to Plume if it is still connected.
  void Send(xpc_object_t message);

  /// Mirrors an approved, active input in its memory-only context until the last owner stops.
  void LiveMicrophone(const std::string& page, const std::string& origin, bool active);

  /// Called by a page after Chromium has released its browser.
  void PageClosed(const std::string& page);

  /// Passes an extension's request to Plume and keeps it until Plume answers.
  void Ask(CefRefPtr<ExtensionCall> call);

  /// Drops a request whose page or worker is gone.
  void Forget(CefRefPtr<ExtensionCall> call);

  /// Releases profile references on the CEF UI thread before CefShutdown.
  void ReleaseContexts();

  /// Called on the UI thread as soon as a space's request context finishes initializing.
  void ContextInitialized(const std::string& key, CefRefPtr<CefRequestContext> context);

  /// Called on the UI thread when one profile's cookie store has reached disk during quit.
  void CookiesSaved();

 private:
  struct PendingPage {
    std::string page;
    std::string url;
    CefRefPtr<PageClient> client;
  };

  struct MicrophoneUse {
    cef_content_setting_values_t restore;
    std::set<std::string> owners;
  };

  struct ContextEntry {
    CefRefPtr<CefRequestContext> context;
    std::shared_ptr<ProxyGuard> guard;
    bool initialized = false;
    std::vector<PendingPage> waiting;
    std::map<std::string, MicrophoneUse> microphones;
    CefRefPtr<WorkerEvents> events;
  };

  Engine() = default;
  void Receive(xpc_object_t message);
  void Create(const std::string& page, xpc_object_t message);
  void UpdateProxy(xpc_object_t message);
  void ApplyProxy(const std::string& key, ContextEntry& entry, bool clear_auth_cache);
  void ApplyCookiePolicy(ContextEntry& entry);
  bool ApplyGlobalDnsPreferences();
  // The person's choice. Proxy rules in any open profile still turn encrypted lookups off.
  bool secure_dns_ = false;
  bool RemoveSpace(xpc_object_t message);
  /// Makes Chromium refuse the certificates in a list that Plume verified. Answers once it’s in use.
  void UseSecurityList(const std::string& request, xpc_object_t message);
  void ChangeExtension(xpc_object_t message, const std::string& request, bool install);
  bool ChooseExtension(xpc_object_t message);
  void AnswerExtension(xpc_object_t message);
  void WakeExtension(xpc_object_t message);
  void Quit();
  // Closes every page once cookies are saved or the save deadline passes. Runs once.
  void ClosePages();
  ContextEntry& Context(const std::string& space, bool in_memory);

  xpc_listener_t listener_ = nullptr;
  xpc_session_t session_ = nullptr;
  std::string profiles_;
  std::map<std::string, CefRefPtr<PageClient>> pages_;
  // Each page's opening message, held until the page closes. launchd runs an XPC service at background
  // priority unless a message is outstanding, and Chromium's audio then misses its deadlines.
  std::map<std::string, xpc_object_t> activity_;
  // Memory-only profiles are shared just until their last page closes.
  std::map<std::string, std::string> ephemeral_pages_;
  std::map<std::string, ContextEntry> contexts_;
  CefRefPtr<CefRequestContext> base_;
  std::map<std::string, ProxySettings> proxy_settings_;
  std::vector<ActiveExtension> extensions_;
  std::map<int64_t, CefRefPtr<ExtensionCall>> calls_;
  int64_t last_call_ = 0;
  // Until Chromium runs, messages wait here and an early goodbye is only noted.
  std::vector<xpc_object_t> early_;
  std::string approvals_;
  bool greeted_ = false;
  bool open_ = false;
  bool left_ = false;
  bool quitting_ = false;
  // Pages close only after this, so the message loop can't end before the cookie save finishes.
  bool closing_ = false;
  int unsaved_profiles_ = 0;
};

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_ENGINE_ENGINE_H_
