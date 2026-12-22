// Chrome Web Store extensions: their files, the requests their scripts make and the events that wake them.
//
// Plume.app downloads, verifies and unpacks a package inside the App Sandbox. The engine only takes the
// prepared folder, checks that its files and identifier agree, and loads it the next time it starts.

#ifndef PLUME_ENGINE_EXTENSIONS_H_
#define PLUME_ENGINE_EXTENSIONS_H_

#ifdef __cplusplus

#include <deque>
#include <filesystem>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "include/cef_browser.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_registration.h"
#include "include/cef_resource_handler.h"
#include "include/cef_resource_request_handler.h"

namespace plume {

/// The address extension scripts use to reach Plume. It never leaves the engine.
inline constexpr char kExtensionBridge[] = "https://plume-extension.invalid/";

/// Whether text is a Chrome extension identifier: 32 letters from a to p.
bool IsExtensionIdentifier(const std::string& value);

/// The folders of installed store extensions for one profile family.
///
/// Chromium reads these files while it runs, so changes wait here until the next start.
class ExtensionFiles {
 public:
  explicit ExtensionFiles(const std::filesystem::path& profiles);

  /// Copies a prepared folder that replaces this extension at the next start.
  ///
  /// `source` must be a folder of ordinary files owned by this user whose manifest key gives `id`.
  bool Stage(const std::string& id, const std::string& source);

  /// Asks the next start to delete this extension and what it saved in every profile.
  bool Discard(const std::string& id);

  /// Applies waiting changes. Call it before Chromium starts, while holding the profile lock.
  void Apply();

  /// The folders to load, each checked again. Call it after `Apply`.
  std::vector<std::string> Installed() const;

 private:
  const std::filesystem::path profiles_;
  const std::filesystem::path installed_;
  const std::filesystem::path waiting_;
};

/// One request from an extension's script, answered by Plume.
///
/// Chromium reads it from its own thread. Everything else happens on the main thread.
class ExtensionCall final : public CefResourceHandler {
 public:
  ExtensionCall(std::string space, std::string extension);

  bool Open(CefRefPtr<CefRequest> request, bool& handle_request, CefRefPtr<CefCallback> callback) override;
  void GetResponseHeaders(CefRefPtr<CefResponse> response, int64_t& length, CefString& redirect) override;
  bool Read(void* data, int wanted, int& read, CefRefPtr<CefResourceReadCallback> callback) override;
  void Cancel() override;

  /// Sends Plume's JSON answer to the script.
  void Answer(std::string body);

  const std::string space;
  const std::string extension;
  /// The function's name and its JSON arguments, set before Plume hears about the call.
  std::string method;
  std::string values;

 private:
  std::mutex mutex_;
  CefRefPtr<CefCallback> callback_;
  std::string body_;
  size_t offset_ = 0;
  IMPLEMENT_REFCOUNTING(ExtensionCall);
};

/// Handles a request for the bridge address, or returns nothing for any other address.
///
/// Only an extension's own worker and pages get an answer. `initiator` comes from Chromium, so a website
/// can't claim to be one. An empty `space` means a memory-only profile, where no store extension runs.
CefRefPtr<CefResourceRequestHandler> ExtensionRequest(CefRefPtr<CefRequest> request, const std::string& space,
                                                      const CefString& initiator);

/// Wakes extension workers in one profile with events from Plume.
///
/// Chromium starts a sleeping worker for a push message, so nothing has to keep it running. The message
/// goes through Chromium's in-process DevTools channel. No debugging port is open and no server is involved.
class WorkerEvents final : public CefDevToolsMessageObserver {
 public:
  explicit WorkerEvents(CefRefPtr<CefBrowser> browser) : browser_(std::move(browser)) {}

  /// Starts listening for worker registrations. Returns false when the page can't be used.
  bool Start();
  /// Delivers a JSON event now, or once this extension's worker has finished installing.
  void Send(const std::string& extension, const std::string& body);
  /// Whether the page that carries the channel is still open.
  bool Usable() const;

  void OnDevToolsEvent(CefRefPtr<CefBrowser> browser, const CefString& method, const void* params,
                       size_t size) override;
  void OnDevToolsAgentDetached(CefRefPtr<CefBrowser> browser) override;

 private:
  void Deliver(const std::string& extension, const std::string& registration, const std::string& body);
  void Flush();

  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefRegistration> registration_;
  std::map<std::string, std::string> workers_;  // Extension to registration.
  std::set<std::string> active_;                // Registrations that can take events.
  std::deque<std::pair<std::string, std::string>> waiting_;
  IMPLEMENT_REFCOUNTING(WorkerEvents);
};

/// Closes any window that Chromium opens by itself, such as one an extension creates.
CefRefPtr<CefClient> WindowRefusal();

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_ENGINE_EXTENSIONS_H_
