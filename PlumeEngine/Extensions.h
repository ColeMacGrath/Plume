// Chrome Web Store extensions: their files, the requests their scripts make and the events that wake them.
//
// Plume.app downloads, verifies and unpacks a package inside the App Sandbox. The engine only takes the
// prepared folder, checks that its files and identifier agree, and loads it the next time it starts.

#ifndef PLUME_ENGINE_EXTENSIONS_H_
#define PLUME_ENGINE_EXTENSIONS_H_

#ifdef __cplusplus

#import <Foundation/Foundation.h>

#include <deque>
#include <filesystem>
#include <map>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "include/cef_browser.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_preference.h"
#include "include/cef_registration.h"
#include "include/cef_resource_handler.h"
#include "include/cef_resource_request_handler.h"

namespace plume {

/// The address extension scripts use to reach Plume. It never leaves the engine.
inline constexpr char kExtensionBridge[] = "https://plume-extension.invalid/";

/// Whether text is a Chrome extension identifier: 32 letters from a to p.
bool IsExtensionIdentifier(const std::string& value);

/// What the person decided about one extension. Everything beyond its installation starts as refused.
struct ExtensionChoice {
  bool enabled = true;
  /// Whether it may run scripts that no store reviewed.
  bool user_scripts = false;
  /// Optional access the person agreed to later: permission names and site patterns.
  std::vector<std::string> permissions;
  std::vector<std::string> origins;
};

/// Reads a choice from JSON. Returns nothing unless every value has the expected form.
std::optional<ExtensionChoice> ParseChoice(const std::string& json);

/// An extension that Plume verified and the person left on, as Plume's signed connection names it.
struct ApprovedExtension {
  /// One version that may run, with the choice for exactly that version.
  struct Version {
    /// The files Plume prepared.
    ///
    /// Empty only for an extension from before Plume kept this. Its files are accepted once and then named in the reply.
    std::string digest;
    ExtensionChoice choice;
  };
  std::string id;
  /// The version in use and, while an update waits, the next one.
  std::vector<Version> versions;

  /// The version with these files, or null.
  const Version* Find(const std::string& digest) const;
};

/// Reads Plume's list from JSON. Leaves out every entry that doesn't have the expected form.
std::vector<ApprovedExtension> ParseApprovals(const std::string& json);

/// An extension Chromium loads in this run, with the choice its files were prepared for.
struct ActiveExtension {
  std::string id;
  std::string folder;
  std::string digest;
  ExtensionChoice choice;
};

/// The digest of every file's path and SHA-256, sorted. Empty on any surprise, such as a link.
///
/// Skips the `_metadata` folder, where Chromium keeps its own rule indexes, and one file named by `skipped`.
/// PlumeEngine/runtime.py and ChromeExtension.swift compute the same value.
std::string TreeDigest(NSURL* folder, NSString* skipped);

/// The folders of installed store extensions for one profile family.
///
/// Chromium reads these files while it runs, so changes wait here until the next start.
class ExtensionFiles {
 public:
  explicit ExtensionFiles(const std::filesystem::path& profiles);

  /// Copies a prepared folder that replaces this extension at the next start.
  ///
  /// `source` must be a folder of ordinary files owned by this user whose prepared manifest gives `id`.
  bool Stage(const std::string& id, const std::string& source);

  /// Asks the next start to delete this extension and what it saved in every profile.
  ///
  /// The request stays until all of it is gone. The same extension added again waits for that.
  bool Discard(const std::string& id);

  /// Applies waiting changes. Call it before Chromium starts, while holding the profile lock.
  ///
  /// A new version replaces the old one only after its files matched the list. Until the change is complete, the old
  /// one can be put back. A version that isn't on the list waits.
  void Apply(const std::vector<ApprovedExtension>& approved);

  /// The approved extensions whose files are exactly the ones Plume prepared. Call it after `Apply`.
  ///
  /// Writes each manifest for the person's choice first, so Chromium never learns about refused access.
  /// Another program can also write to these folders, so whatever else is in them stays off.
  std::vector<ActiveExtension> Installed(const std::vector<ApprovedExtension>& approved) const;

 private:
  bool Erase(const std::string& id) const;
  void Promote(const ApprovedExtension& item) const;

  const std::filesystem::path profiles_;
  const std::filesystem::path installed_;
  const std::filesystem::path waiting_;
};

/// The folder of the profile that Chromium opens for itself.
inline constexpr char kBaseProfile[] = "Default";

/// Keeps every extension out of the profile that Chromium opens for itself.
///
/// Chromium loads the listed extensions in each profile, and its own one belongs to no space. A second copy would run
/// there without the space's proxy, cookies or erasure. Call it before Chromium starts. When it returns false, start
/// without extensions.
bool CloseBaseProfile(const std::filesystem::path& profiles);

/// Sets what Chromium's own extension settings allow in one profile.
///
/// "Allow User Scripts" follows the person's choice. This is the second of two locks, because without the choice the
/// manifest doesn't name the permission either. "Allow access to file URLs" is always off.
void ApplyAccess(CefRefPtr<CefPreferenceManager> preferences, const std::vector<ActiveExtension>& active);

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
  /// The browser that asked, as Chromium reports it. A worker has none.
  int browser = 0;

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
