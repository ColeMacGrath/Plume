#include "Extensions.h"

#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>

#include <copyfile.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cstring>

#include "Engine.h"
#include "Messages.h"
#include "include/cef_parser.h"
#include "include/cef_values.h"

namespace plume {

namespace {

constexpr size_t kMaxFiles = 20000;
constexpr off_t kMaxBytes = 600LL << 20;
constexpr size_t kMaxEvents = 64;

/// The identifier Chromium derives from a manifest's public key, or empty.
std::string IdentifierFromManifest(const std::filesystem::path& folder) {
  NSURL* file = [NSURL fileURLWithFileSystemRepresentation:(folder / "manifest.json").c_str()
                                               isDirectory:NO
                                             relativeToURL:nil];
  NSData* data = [NSData dataWithContentsOfURL:file];
  if (!data || data.length > (4 << 20)) return {};
  NSDictionary* manifest = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  if (![manifest isKindOfClass:[NSDictionary class]] || ![manifest[@"key"] isKindOfClass:[NSString class]]) return {};
  NSData* key = [[NSData alloc] initWithBase64EncodedString:manifest[@"key"] options:0];
  if (key.length == 0 || key.length > 4096) return {};
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(key.bytes, static_cast<CC_LONG>(key.length), digest);
  std::string id;
  for (size_t index = 0; index < 16; ++index) {
    id.push_back(static_cast<char>('a' + (digest[index] >> 4)));
    id.push_back(static_cast<char>('a' + (digest[index] & 0xF)));
  }
  return id;
}

/// Whether a folder holds only ordinary files and folders of this user, within the limits.
bool IsPlainTree(const std::filesystem::path& folder) {
  struct stat info{};
  if (lstat(folder.c_str(), &info) != 0 || !S_ISDIR(info.st_mode) || info.st_uid != geteuid()) return false;
  std::error_code error;
  size_t files = 0;
  off_t bytes = 0;
  std::filesystem::recursive_directory_iterator item(folder, error);
  for (; !error && item != std::filesystem::recursive_directory_iterator{}; item.increment(error)) {
    if (lstat(item->path().c_str(), &info) != 0 || info.st_uid != geteuid() || ++files > kMaxFiles) return false;
    if (S_ISDIR(info.st_mode)) continue;
    if (!S_ISREG(info.st_mode) || info.st_nlink != 1) return false;
    bytes += info.st_size;
    if (bytes > kMaxBytes) return false;
  }
  return !error && files > 0;
}

bool MakeFolder(const std::filesystem::path& folder) {
  struct stat info{};
  if (mkdir(folder.c_str(), 0700) != 0 && errno != EEXIST) return false;
  return lstat(folder.c_str(), &info) == 0 && S_ISDIR(info.st_mode) && info.st_uid == geteuid();
}

class BridgeRequests final : public CefResourceRequestHandler {
 public:
  explicit BridgeRequests(CefRefPtr<CefResourceHandler> handler) : handler_(std::move(handler)) {}
  ReturnValue OnBeforeResourceLoad(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>,
                                   CefRefPtr<CefCallback>) override {
    return handler_ ? RV_CONTINUE : RV_CANCEL;
  }
  CefRefPtr<CefResourceHandler> GetResourceHandler(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>,
                                                   CefRefPtr<CefRequest>) override {
    return handler_;
  }
  void OnProtocolExecution(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>,
                           bool& allow) override {
    allow = false;
  }

 private:
  const CefRefPtr<CefResourceHandler> handler_;
  IMPLEMENT_REFCOUNTING(BridgeRequests);
};

class ClosingClient final : public CefClient, public CefLifeSpanHandler {
 public:
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override { browser->GetHost()->CloseBrowser(true); }

 private:
  IMPLEMENT_REFCOUNTING(ClosingClient);
};

}  // namespace

bool IsExtensionIdentifier(const std::string& value) {
  return value.size() == 32 &&
         std::all_of(value.begin(), value.end(), [](char letter) { return letter >= 'a' && letter <= 'p'; });
}

// MARK: Files

ExtensionFiles::ExtensionFiles(const std::filesystem::path& profiles)
    : profiles_(profiles), installed_(profiles / ".store"), waiting_(profiles / ".store-waiting") {}

bool ExtensionFiles::Stage(const std::string& id, const std::string& source) {
  if (!IsExtensionIdentifier(id) || !MakeFolder(waiting_)) return false;
  const auto partial = waiting_ / ("partial-" + id);
  std::error_code error;
  std::filesystem::remove_all(partial, error);
  // On the same volume this shares the files' storage until one side changes.
  const bool copied = !error && copyfile(source.c_str(), partial.c_str(), nullptr,
                                         COPYFILE_DATA | COPYFILE_RECURSIVE | COPYFILE_CLONE | COPYFILE_NOFOLLOW) == 0;
  if (!copied || !IsPlainTree(partial) || IdentifierFromManifest(partial) != id) {
    std::filesystem::remove_all(partial, error);
    return false;
  }
  std::filesystem::remove_all(waiting_ / id, error);
  std::filesystem::remove(waiting_ / ("discard-" + id), error);
  std::filesystem::rename(partial, waiting_ / id, error);
  return !error;
}

bool ExtensionFiles::Discard(const std::string& id) {
  if (!IsExtensionIdentifier(id) || !MakeFolder(waiting_)) return false;
  std::error_code error;
  std::filesystem::remove_all(waiting_ / id, error);
  const int marker = open((waiting_ / ("discard-" + id)).c_str(), O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_WRONLY, 0600);
  if (marker < 0) return false;
  close(marker);
  return !error;
}

void ExtensionFiles::Apply() {
  if (!MakeFolder(installed_) || !MakeFolder(waiting_)) return;
  std::error_code error;
  std::vector<std::filesystem::path> items;
  for (std::filesystem::directory_iterator item(waiting_, error);
       !error && item != std::filesystem::directory_iterator{}; item.increment(error)) {
    items.push_back(item->path());
  }
  for (const auto& item : items) {
    const auto name = item.filename().string();
    if (name.starts_with("discard-") && IsExtensionIdentifier(name.substr(8))) {
      const auto id = name.substr(8);
      std::filesystem::remove_all(installed_ / id, error);
      bool cleared = !error;
      // What the extension saved goes with it, in every space.
      for (std::filesystem::directory_iterator profile(profiles_, error);
           !error && profile != std::filesystem::directory_iterator{}; profile.increment(error)) {
        if (!IsSpaceIdentifier(profile->path().filename().string())) continue;
        const auto origin = "chrome-extension_" + id + "_0.indexeddb";
        for (const auto& saved : {std::filesystem::path("Local Extension Settings") / id,
                                  std::filesystem::path("Sync Extension Settings") / id,
                                  std::filesystem::path("Managed Extension Settings") / id,
                                  std::filesystem::path("IndexedDB") / (origin + ".leveldb"),
                                  std::filesystem::path("IndexedDB") / (origin + ".blob")}) {
          std::error_code failure;
          std::filesystem::remove_all(profile->path() / saved, failure);
          cleared = cleared && !failure;
        }
      }
      if (cleared) std::filesystem::remove(item, error);
    } else if (IsExtensionIdentifier(name) && IsPlainTree(item)) {
      // Chromium keeps its own indexes in the old folder, so nothing of it is reused.
      std::filesystem::remove_all(installed_ / name, error);
      if (!error) std::filesystem::rename(item, installed_ / name, error);
    } else {
      std::filesystem::remove_all(item, error);
    }
  }
}

std::vector<std::string> ExtensionFiles::Installed() const {
  std::vector<std::string> folders;
  std::error_code error;
  for (std::filesystem::directory_iterator item(installed_, error);
       !error && item != std::filesystem::directory_iterator{}; item.increment(error)) {
    const auto id = item->path().filename().string();
    // The switch that lists folders separates them with commas.
    if (!IsExtensionIdentifier(id) || item->path().string().find(',') != std::string::npos) continue;
    if (IsPlainTree(item->path()) && IdentifierFromManifest(item->path()) == id) {
      folders.push_back(item->path().string());
    }
  }
  std::sort(folders.begin(), folders.end());
  return folders;
}

// MARK: Calls

ExtensionCall::ExtensionCall(std::string space, std::string extension)
    : space(std::move(space)), extension(std::move(extension)) {}

bool ExtensionCall::Open(CefRefPtr<CefRequest> request, bool& handle_request, CefRefPtr<CefCallback> callback) {
  handle_request = true;
  const std::string url = request->GetURL().ToString();
  method = url.substr(std::min(url.size(), strlen(kExtensionBridge)));
  if (request->GetMethod() != "POST" || method.empty() || method.size() > 64 ||
      !std::all_of(method.begin(), method.end(), [](char letter) {
        return (letter >= 'a' && letter <= 'z') || (letter >= 'A' && letter <= 'Z') || letter == '.';
      })) {
    return false;
  }
  CefPostData::ElementVector parts;
  if (auto post = request->GetPostData()) post->GetElements(parts);
  for (const auto& part : parts) {
    const size_t size = part->GetBytesCount();
    if (part->GetType() != PDE_TYPE_BYTES || values.size() + size > message::kMaxExtensionBytes) return false;
    const size_t start = values.size();
    values.resize(start + size);
    if (part->GetBytes(size, values.data() + start) != size) return false;
  }
  // XPC text ends at the first zero byte, so one could hide the rest from Plume.
  if (values.find('\0') != std::string::npos) return false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    callback_ = callback;
  }
  handle_request = false;
  CefRefPtr<ExtensionCall> self(this);
  dispatch_async(dispatch_get_main_queue(), ^{
    Engine::Shared().Ask(self);
  });
  return true;
}

void ExtensionCall::Answer(std::string body) {
  CefRefPtr<CefCallback> callback;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!callback_) return;
    body_ = std::move(body);
    callback.swap(callback_);
  }
  callback->Continue();
}

void ExtensionCall::Cancel() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    callback_ = nullptr;
  }
  CefRefPtr<ExtensionCall> self(this);
  dispatch_async(dispatch_get_main_queue(), ^{
    Engine::Shared().Forget(self);
  });
}

void ExtensionCall::GetResponseHeaders(CefRefPtr<CefResponse> response, int64_t& length, CefString& redirect) {
  std::lock_guard<std::mutex> lock(mutex_);
  response->SetStatus(200);
  response->SetMimeType("application/json");
  // The caller's own origin, which Chromium already verified.
  response->SetHeaderByName("Access-Control-Allow-Origin", "chrome-extension://" + extension, true);
  response->SetHeaderByName("Cache-Control", "no-store", true);
  length = static_cast<int64_t>(body_.size());
}

bool ExtensionCall::Read(void* data, int wanted, int& read, CefRefPtr<CefResourceReadCallback> callback) {
  std::lock_guard<std::mutex> lock(mutex_);
  read = static_cast<int>(std::min(body_.size() - offset_, static_cast<size_t>(std::max(wanted, 0))));
  if (read == 0) return false;
  memcpy(data, body_.data() + offset_, static_cast<size_t>(read));
  offset_ += static_cast<size_t>(read);
  return true;
}

CefRefPtr<CefResourceRequestHandler> ExtensionRequest(CefRefPtr<CefRequest> request, const std::string& space,
                                                      const CefString& initiator) {
  if (!request->GetURL().ToString().starts_with(kExtensionBridge)) return nullptr;
  constexpr std::string_view scheme = "chrome-extension://";
  std::string caller = initiator.ToString();
  if (caller.ends_with("/")) caller.pop_back();
  const bool known = !space.empty() && caller.starts_with(scheme) && IsExtensionIdentifier(caller.substr(scheme.size()));
  // Without a handler the request is canceled, so the address never reaches the network either way.
  return new BridgeRequests(known ? new ExtensionCall(space, caller.substr(scheme.size())) : nullptr);
}

// MARK: Events

bool WorkerEvents::Start() {
  if (!browser_ || !browser_->IsValid()) return false;
  registration_ = browser_->GetHost()->AddDevToolsMessageObserver(this);
  return registration_ && browser_->GetHost()->ExecuteDevToolsMethod(0, "ServiceWorker.enable", nullptr) != 0;
}

bool WorkerEvents::Usable() const { return registration_ && browser_ && browser_->IsValid(); }

void WorkerEvents::Send(const std::string& extension, const std::string& body) {
  const auto worker = workers_.find(extension);
  if (worker != workers_.end() && active_.count(worker->second)) return Deliver(extension, worker->second, body);
  if (waiting_.size() >= kMaxEvents) waiting_.pop_front();
  waiting_.emplace_back(extension, body);
}

void WorkerEvents::Flush() {
  auto events = std::exchange(waiting_, {});
  for (auto& [extension, body] : events) Send(extension, body);
}

void WorkerEvents::Deliver(const std::string& extension, const std::string& registration, const std::string& body) {
  if (!Usable()) return;
  auto params = CefDictionaryValue::Create();
  params->SetString("origin", "chrome-extension://" + extension + "/");
  params->SetString("registrationId", registration);
  params->SetString("data", body);
  (void)browser_->GetHost()->ExecuteDevToolsMethod(0, "ServiceWorker.deliverPushMessage", params);
}

void WorkerEvents::OnDevToolsEvent(CefRefPtr<CefBrowser> browser, const CefString& method, const void* params,
                                   size_t size) {
  const bool registered = method == "ServiceWorker.workerRegistrationUpdated";
  if ((!registered && method != "ServiceWorker.workerVersionUpdated") || !params || size == 0 || size > (1 << 20)) {
    return;
  }
  auto value = CefParseJSON(params, size, JSON_PARSER_RFC);
  auto object = value && value->GetType() == VTYPE_DICTIONARY ? value->GetDictionary() : nullptr;
  auto list = object ? object->GetList(registered ? "registrations" : "versions") : nullptr;
  for (size_t index = 0; list && index < list->GetSize(); ++index) {
    auto item = list->GetDictionary(index);
    if (!item) continue;
    const std::string registration = item->GetString("registrationId").ToString();
    if (!registered) {
      // Chromium drops an event for a worker that is still installing.
      if (item->GetString("status") == "activated") active_.insert(registration);
      continue;
    }
    constexpr std::string_view scheme = "chrome-extension://";
    const std::string scope = item->GetString("scopeURL").ToString();
    const std::string id = scope.size() == scheme.size() + 33 && scope.starts_with(scheme) && scope.ends_with("/")
                               ? scope.substr(scheme.size(), 32)
                               : std::string();
    if (!IsExtensionIdentifier(id)) continue;
    if (item->GetBool("isDeleted")) {
      active_.erase(registration);
      const auto known = workers_.find(id);
      if (known != workers_.end() && known->second == registration) workers_.erase(known);
      continue;
    }
    workers_[id] = registration;
  }
  if (!waiting_.empty()) Flush();
}

void WorkerEvents::OnDevToolsAgentDetached(CefRefPtr<CefBrowser> browser) {
  registration_ = nullptr;
  browser_ = nullptr;
}

CefRefPtr<CefClient> WindowRefusal() { return new ClosingClient(); }

}  // namespace plume
