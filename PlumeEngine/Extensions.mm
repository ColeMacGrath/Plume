#include "Extensions.h"

#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>

#include <copyfile.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cstring>
#include <optional>

#include "Engine.h"
#include "Messages.h"
#include "include/cef_parser.h"
#include "include/cef_values.h"

namespace plume {

namespace {

constexpr size_t kMaxFiles = 20000;
constexpr off_t kMaxBytes = 600LL << 20;
constexpr size_t kMaxEvents = 64;
constexpr size_t kMaxExtensions = 256;
/// What Chromium reads. The engine writes it before every start.
constexpr char kManifest[] = "manifest.json";
/// What Plume.app prepared. Chromium's copy always comes from this one, which the digest covers.
constexpr char kRecord[] = "plume-manifest.json";

std::string Hex(const unsigned char* bytes, size_t count) {
  static const char digits[] = "0123456789abcdef";
  std::string text;
  text.reserve(count * 2);
  for (size_t index = 0; index < count; ++index) {
    text.push_back(digits[bytes[index] >> 4]);
    text.push_back(digits[bytes[index] & 0xF]);
  }
  return text;
}

/// The SHA-256 of a file, or empty when it can't be read.
std::string FileDigest(NSURL* url) {
  NSFileHandle* handle = [NSFileHandle fileHandleForReadingFromURL:url error:nil];
  if (!handle) {
    return std::string();
  }
  CC_SHA256_CTX context;
  CC_SHA256_Init(&context);
  while (true) {
    @autoreleasepool {
      NSData* block = [handle readDataUpToLength:1 << 20 error:nil];
      if (!block) {
        return std::string();
      }
      if (block.length == 0) {
        break;
      }
      CC_SHA256_Update(&context, block.bytes, static_cast<CC_LONG>(block.length));
    }
  }
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256_Final(digest, &context);
  return Hex(digest, sizeof digest);
}

/// Chromium's identifier for a public key, or for the path of a folder.
std::string Identifier(const void* bytes, size_t size) {
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(bytes, static_cast<CC_LONG>(size), digest);
  std::string id;
  for (size_t index = 0; index < 16; ++index) {
    id.push_back(static_cast<char>('a' + (digest[index] >> 4)));
    id.push_back(static_cast<char>('a' + (digest[index] & 0xF)));
  }
  return id;
}

/// The identifier Chromium derives from a prepared manifest's public key, or empty.
std::string IdentifierFromManifest(const std::filesystem::path& folder) {
  NSURL* file = [NSURL fileURLWithFileSystemRepresentation:(folder / kRecord).c_str()
                                               isDirectory:NO
                                             relativeToURL:nil];
  NSData* data = [NSData dataWithContentsOfURL:file];
  if (!data || data.length > (4 << 20)) return {};
  NSDictionary* manifest = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  if (![manifest isKindOfClass:[NSDictionary class]] || ![manifest[@"key"] isKindOfClass:[NSString class]]) return {};
  NSData* key = [[NSData alloc] initWithBase64EncodedString:manifest[@"key"] options:0];
  if (key.length == 0 || key.length > 4096) return {};
  return Identifier(key.bytes, key.length);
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

NSArray<NSString*>* Texts(id value) {
  NSMutableArray<NSString*>* texts = [NSMutableArray array];
  if ([value isKindOfClass:[NSArray class]]) {
    for (id item in static_cast<NSArray*>(value)) {
      if ([item isKindOfClass:[NSString class]] && static_cast<NSString*>(item).UTF8String) [texts addObject:item];
    }
  }
  return texts;
}

NSArray<NSString*>* Texts(const std::vector<std::string>& values) {
  NSMutableArray<NSString*>* texts = [NSMutableArray array];
  for (const auto& value : values) {
    if (NSString* text = [NSString stringWithUTF8String:value.c_str()]) [texts addObject:text];
  }
  return texts;
}

NSURL* FileAt(const std::filesystem::path& path) {
  return [NSURL fileURLWithFileSystemRepresentation:path.c_str() isDirectory:NO relativeToURL:nil];
}

NSURL* FolderAt(const std::filesystem::path& path) {
  return [NSURL fileURLWithFileSystemRepresentation:path.c_str() isDirectory:YES relativeToURL:nil];
}

/// Access that Plume never gives, whatever the files say.
///
/// Plume.app already takes it out. An extension from an earlier Plume may still name it.
bool IsWithheld(NSString* permission) {
  static NSSet<NSString*>* const names = [NSSet setWithObjects:@"contentSettings", @"debugger", @"management",
                                          @"nativeMessaging", @"privacy", @"proxy", @"userScripts", nil];
  return [names containsObject:permission];
}

/// Writes the manifest that Chromium reads, from the one Plume.app prepared.
///
/// That one never names the `userScripts` permission. Only this function adds it, and only for the person's choice,
/// so a missed step anywhere leaves scripts off. `choice` keeps only what was applied.
bool Arrange(const std::filesystem::path& folder, ExtensionChoice& choice) {
  NSData* data = [NSData dataWithContentsOfURL:FileAt(folder / kRecord)];
  NSMutableDictionary* manifest =
      data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
  if (![manifest isKindOfClass:[NSMutableDictionary class]]) return false;
  // Files from an earlier Plume keep the developer's lists here. Those from before that get nothing extra.
  NSDictionary* kept = [manifest[@"plume"] isKindOfClass:[NSDictionary class]] ? manifest[@"plume"] : @{};
  if (kept.count == 0) choice = ExtensionChoice{choice.enabled, false, {}, {}};
  choice.user_scripts = choice.user_scripts && (__bridge CFTypeRef)kept[@"userScripts"] == kCFBooleanTrue;
  const auto original = [&](NSString* key) { return [Texts(kept[key] ?: manifest[key]) mutableCopy]; };

  NSMutableArray<NSString*>* permissions = original(@"permissions");
  NSMutableArray<NSString*>* optional = original(@"optional_permissions");
  NSMutableArray<NSString*>* hosts = original(@"host_permissions");
  // Only what the developer declared as optional.
  for (NSString* name in Texts(choice.permissions)) {
    if ([optional containsObject:name] && ![permissions containsObject:name]) [permissions addObject:name];
  }
  // Plume.app compared each site with this version's own list.
  if ([original(@"optional_host_permissions") count] > 0) {
    for (NSString* pattern in Texts(choice.origins)) {
      if (![hosts containsObject:pattern]) [hosts addObject:pattern];
    }
  }
  [permissions filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString* name, NSDictionary*) {
                 return !IsWithheld(name);
               }]];
  [hosts filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString* pattern, NSDictionary*) {
           return ![pattern.lowercaseString hasPrefix:@"file:"];
         }]];
  if (choice.user_scripts) [permissions addObject:@"userScripts"];
  const auto put = [&](NSString* key, NSArray* values) {
    if (values.count > 0) manifest[key] = values; else [manifest removeObjectForKey:key];
  };
  put(@"permissions", permissions);
  // Chromium's profile remembers optional access and gives it back while the manifest still offers it, even after
  // the person took it back or removed the extension. So the manifest offers none. Plume answers those requests.
  put(@"optional_permissions", @[]);
  put(@"optional_host_permissions", @[]);
  put(@"host_permissions", hosts);
  NSData* changed = [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingSortedKeys error:nil];
  NSURL* file = FileAt(folder / kManifest);
  return changed && ([changed isEqualToData:[NSData dataWithContentsOfURL:file]] ||
                     [changed writeToURL:file options:NSDataWritingAtomic error:nil]);
}

bool MakeFolder(const std::filesystem::path& folder) {
  struct stat info{};
  if (mkdir(folder.c_str(), 0700) != 0 && errno != EEXIST) return false;
  return lstat(folder.c_str(), &info) == 0 && S_ISDIR(info.st_mode) && info.st_uid == geteuid();
}

class BridgeRequests final : public CefResourceRequestHandler {
 public:
  explicit BridgeRequests(CefRefPtr<ExtensionCall> handler) : handler_(std::move(handler)) {}
  ReturnValue OnBeforeResourceLoad(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>,
                                   CefRefPtr<CefCallback>) override {
    return handler_ ? RV_CONTINUE : RV_CANCEL;
  }
  CefRefPtr<CefResourceHandler> GetResourceHandler(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame>,
                                                   CefRefPtr<CefRequest>) override {
    if (handler_) handler_->browser = browser ? browser->GetIdentifier() : 0;
    return handler_;
  }
  void OnProtocolExecution(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>,
                           bool& allow) override {
    allow = false;
  }

 private:
  const CefRefPtr<ExtensionCall> handler_;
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

std::string TreeDigest(NSURL* folder, NSString* skipped) {
  NSFileManager* files = NSFileManager.defaultManager;
  if (![folder.URLByResolvingSymlinksInPath.path isEqualToString:folder.URLByStandardizingPath.path]) return {};
  __block bool failed = false;
  NSArray<NSURLResourceKey>* keys = @[ NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey, NSURLIsDirectoryKey ];
  NSDirectoryEnumerator<NSURL*>* walker = [files enumeratorAtURL:folder
                                      includingPropertiesForKeys:keys
                                                         options:0
                                                    errorHandler:^BOOL(NSURL*, NSError*) {
                                                      failed = true;
                                                      return NO;
                                                    }];
  if (!walker) return {};
  const std::string root = folder.URLByStandardizingPath.path.UTF8String;
  std::vector<std::string> lines;
  for (NSURL* item in walker) {
    NSDictionary<NSURLResourceKey, id>* values = [item resourceValuesForKeys:keys error:nil];
    if ([values[NSURLIsSymbolicLinkKey] boolValue]) {
      return std::string();
    }
    if ([values[NSURLIsDirectoryKey] boolValue]) {
      if (walker.level == 1 && [item.lastPathComponent isEqualToString:@"_metadata"]) {
        [walker skipDescendants];
      }
      continue;
    }
    if (skipped && walker.level == 1 && [item.lastPathComponent isEqualToString:skipped]) continue;
    struct stat info{};
    if (![values[NSURLIsRegularFileKey] boolValue] || lstat(item.fileSystemRepresentation, &info) != 0 ||
        !S_ISREG(info.st_mode) || info.st_nlink != 1 || info.st_size > kMaxBytes || lines.size() >= 32768) {
      return std::string();
    }
    const std::string path = item.URLByStandardizingPath.path.UTF8String;
    if (path.compare(0, root.size() + 1, root + "/") != 0) {
      return std::string();
    }
    const std::string digest = FileDigest(item);
    if (digest.empty()) {
      return std::string();
    }
    lines.push_back(path.substr(root.size() + 1) + std::string(1, '\0') + digest + "\n");
  }
  if (failed || lines.empty()) return {};
  std::sort(lines.begin(), lines.end());
  CC_SHA256_CTX context;
  CC_SHA256_Init(&context);
  for (const std::string& line : lines) {
    CC_SHA256_Update(&context, line.data(), static_cast<CC_LONG>(line.size()));
  }
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256_Final(digest, &context);
  return Hex(digest, sizeof digest);
}

namespace {

id ReadJson(const std::string& json) {
  if (json.empty()) return nil;
  return [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json.data() length:json.size()]
                                         options:0
                                           error:nil];
}

std::optional<ExtensionChoice> ReadChoice(NSDictionary* saved) {
  if (![saved isKindOfClass:[NSDictionary class]]) return std::nullopt;
  // Only true and false count. A number or text is damage, and damage never allows anything.
  const auto flag = [&](NSString* key) -> std::optional<bool> {
    const auto value = (__bridge CFTypeRef)saved[key];
    if (!value || CFGetTypeID(value) != CFBooleanGetTypeID()) return std::nullopt;
    return CFBooleanGetValue(static_cast<CFBooleanRef>(value)) != 0;
  };
  const auto enabled = flag(@"enabled");
  const auto scripts = flag(@"userScripts");
  if (!enabled || !scripts) return std::nullopt;
  ExtensionChoice choice{*enabled, *scripts, {}, {}};
  for (NSString* name in Texts(saved[@"permissions"])) choice.permissions.push_back(name.UTF8String);
  for (NSString* pattern in Texts(saved[@"origins"])) {
    // Websites only. Files and Chromium's own pages are never optional.
    if (![pattern hasPrefix:@"https://"] && ![pattern hasPrefix:@"http://"] && ![pattern hasPrefix:@"*://"]) {
      return std::nullopt;
    }
    choice.origins.push_back(pattern.UTF8String);
  }
  return choice;
}

bool IsDigest(const std::string& value) {
  return value.size() == 64 && value.find_first_not_of("0123456789abcdef") == std::string::npos;
}

}  // namespace

std::optional<ExtensionChoice> ParseChoice(const std::string& json) { return ReadChoice(ReadJson(json)); }

std::vector<ApprovedExtension> ParseApprovals(const std::string& json) {
  std::vector<ApprovedExtension> approved;
  NSArray* list = ReadJson(json);
  if (![list isKindOfClass:[NSArray class]] || list.count > kMaxExtensions) return approved;
  std::set<std::string> seen;
  for (NSDictionary* item in list) {
    if (![item isKindOfClass:[NSDictionary class]] || ![item[@"id"] isKindOfClass:[NSString class]] ||
        ![item[@"versions"] isKindOfClass:[NSArray class]]) continue;
    const std::string id = static_cast<NSString*>(item[@"id"]).UTF8String ?: "";
    NSArray* saved = item[@"versions"];
    if (!IsExtensionIdentifier(id) || saved.count == 0 || saved.count > 2 || seen.contains(id)) continue;
    std::vector<ApprovedExtension::Version> versions;
    for (NSDictionary* version in saved) {
      if (![version isKindOfClass:[NSDictionary class]]) break;
      auto choice = ReadChoice(version[@"choice"]);
      if (!choice || !choice->enabled) break;
      NSObject* digest = version[@"digest"];
      // A damaged digest must not read as an extension without one.
      if (digest && (![digest isKindOfClass:[NSString class]] ||
                     !IsDigest(static_cast<NSString*>(digest).UTF8String ?: ""))) break;
      if (!digest && saved.count > 1) break;
      versions.push_back({digest ? static_cast<NSString*>(digest).UTF8String : "", std::move(*choice)});
    }
    if (versions.size() != saved.count) continue;
    seen.insert(id);
    approved.push_back({id, std::move(versions)});
  }
  std::sort(approved.begin(), approved.end(),
            [](const auto& first, const auto& second) { return first.id < second.id; });
  return approved;
}

const ApprovedExtension::Version* ApprovedExtension::Find(const std::string& digest) const {
  if (digest.empty()) return nullptr;
  for (const auto& version : versions) {
    if (version.digest.empty() || version.digest == digest) return &version;
  }
  return nullptr;
}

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
  // A removal that still waits comes first at the next start, so nothing of the earlier installation returns.
  std::filesystem::remove_all(waiting_ / id, error);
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

bool ExtensionFiles::Erase(const std::string& id) const {
  std::error_code error;
  std::filesystem::remove_all(installed_ / id, error);
  bool cleared = !error;
  std::filesystem::remove_all(waiting_ / ("previous-" + id), error);
  cleared = cleared && !error;
  // What the extension saved goes with it, in every space. Earlier versions also ran it in the base profile.
  std::filesystem::directory_iterator profile(profiles_, error);
  for (; !error && profile != std::filesystem::directory_iterator{}; profile.increment(error)) {
    const auto owner = profile->path().filename().string();
    if (!IsSpaceIdentifier(owner) && owner != kBaseProfile) continue;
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
  // A list of profiles that ended early may have left some out.
  return cleared && !error;
}

void ExtensionFiles::Promote(const ApprovedExtension& item) const {
  const auto current = installed_ / item.id;
  const auto candidate = waiting_ / item.id;
  const auto previous = waiting_ / ("previous-" + item.id);
  std::error_code error;
  // The last start ended between the two steps below, so the old version goes back first.
  if (std::filesystem::exists(previous, error) && !std::filesystem::exists(current, error)) {
    std::filesystem::rename(previous, current, error);
    if (error) return;
  }
  std::filesystem::remove_all(previous, error);
  if (error || !std::filesystem::exists(candidate, error)) return;
  const auto digest = IsPlainTree(candidate) ? TreeDigest(FolderAt(candidate), @(kManifest)) : std::string();
  // It can still be the one that Plume is about to name, so it stays until a newer one or a removal replaces it.
  if (!item.Find(digest) || IdentifierFromManifest(candidate) != item.id) return;
  // Chromium keeps its own indexes in the old folder, so nothing of it is reused.
  const bool replaces = std::filesystem::exists(current, error);
  if (replaces) std::filesystem::rename(current, previous, error);
  if (error) return;
  std::filesystem::rename(candidate, current, error);
  if (error && replaces) {
    std::error_code failure;
    std::filesystem::rename(previous, current, failure);
    return;
  }
  std::filesystem::remove_all(previous, error);
}

void ExtensionFiles::Apply(const std::vector<ApprovedExtension>& approved) {
  if (!MakeFolder(installed_) || !MakeFolder(waiting_)) return;
  std::error_code error;
  std::vector<std::string> names;
  for (std::filesystem::directory_iterator item(waiting_, error);
       !error && item != std::filesystem::directory_iterator{}; item.increment(error)) {
    names.push_back(item->path().filename().string());
  }
  // Without the whole list, a removal could go unnoticed beside the files that came after it.
  if (error) return;
  std::set<std::string> blocked;
  for (const auto& name : names) {
    if (name.starts_with("discard-") && IsExtensionIdentifier(name.substr(8))) {
      const auto id = name.substr(8);
      std::error_code failure;
      if (Erase(id)) std::filesystem::remove(waiting_ / name, failure);
      if (std::filesystem::exists(waiting_ / name, failure) || failure) blocked.insert(id);
    } else if (!IsExtensionIdentifier(name) &&
               !(name.starts_with("previous-") && IsExtensionIdentifier(name.substr(9)))) {
      std::filesystem::remove_all(waiting_ / name, error);
    }
  }
  for (const auto& item : approved) {
    if (!blocked.contains(item.id)) Promote(item);
  }
}

std::vector<ActiveExtension> ExtensionFiles::Installed(const std::vector<ApprovedExtension>& approved) const {
  std::vector<ActiveExtension> active;
  for (const auto& item : approved) {
    const auto folder = installed_ / item.id;
    // The switch that lists folders separates them with commas.
    if (folder.string().find(',') != std::string::npos || !IsPlainTree(folder)) continue;
    std::error_code error;
    const bool unnamed = item.versions.front().digest.empty();
    if (unnamed && !std::filesystem::exists(folder / kRecord, error)) {
      // Prepared by an earlier Plume, whose manifest already holds the developer's lists.
      std::filesystem::copy_file(folder / kManifest, folder / kRecord, error);
      if (error) continue;
    }
    const auto digest = TreeDigest(FolderAt(folder), @(kManifest));
    const auto* version = item.Find(digest);
    if (!version || IdentifierFromManifest(folder) != item.id) continue;
    auto choice = version->choice;
    if (Arrange(folder, choice)) active.push_back({item.id, folder.string(), digest, std::move(choice)});
  }
  return active;
}

bool CloseBaseProfile(const std::filesystem::path& profiles) {
  const auto folder = profiles / kBaseProfile;
  const auto file = folder / "Preferences";
  if (!MakeFolder(folder)) return false;
  NSMutableDictionary* settings = nil;
  struct stat info{};
  if (lstat(file.c_str(), &info) == 0) {
    if (!S_ISREG(info.st_mode) || info.st_uid != geteuid() || info.st_nlink != 1 || info.st_size > (64LL << 20)) {
      return false;
    }
    NSData* data = [NSData dataWithContentsOfURL:FileAt(file)];
    if (!data) return false;
    settings = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
  } else if (errno != ENOENT) {
    return false;
  }
  // Chromium also starts over when it can't read this file.
  if (![settings isKindOfClass:[NSMutableDictionary class]]) settings = [NSMutableDictionary dictionary];
  NSMutableDictionary* extensions = settings[@"extensions"];
  if (![extensions isKindOfClass:[NSMutableDictionary class]]) extensions = [NSMutableDictionary dictionary];
  if ((__bridge CFTypeRef)extensions[@"disabled"] == kCFBooleanTrue) return true;
  extensions[@"disabled"] = @YES;
  settings[@"extensions"] = extensions;
  NSData* changed = [NSJSONSerialization dataWithJSONObject:settings options:0 error:nil];
  return changed && [changed writeToURL:FileAt(file) options:NSDataWritingAtomic error:nil] &&
         chmod(file.c_str(), 0600) == 0;
}

void ApplyAccess(CefRefPtr<CefPreferenceManager> preferences, const std::vector<ActiveExtension>& active) {
  constexpr char settings[] = "extensions.settings";
  constexpr char scripts[] = "user_scripts_enabled";
  constexpr char files[] = "newAllowFileAccess";
  if (!preferences) return;
  // No extension may start an app on this Mac, even if its manifest got past Plume.
  auto everyone = CefListValue::Create();
  everyone->SetString(0, "*");
  auto blocked = CefValue::Create();
  blocked->SetList(everyone);
  auto never = CefValue::Create();
  never->SetBool(false);
  CefString refusal;
  (void)preferences->SetPreference("native_messaging.blocklist", blocked, refusal);
  (void)preferences->SetPreference("native_messaging.user_level_hosts", never, refusal);
  if (!preferences->CanSetPreference(settings)) return;
  auto current = preferences->GetPreference(settings);
  auto known = current && current->GetType() == VTYPE_DICTIONARY ? current->GetDictionary()->Copy(false)
                                                                 : CefDictionaryValue::Create();
  std::set<std::string> chosen;
  for (const auto& item : active) {
    if (item.choice.user_scripts) chosen.insert(item.id);
  }
  bool changed = false;
  // Every extension this profile has ever seen, so an old agreement can't outlive its choice.
  CefDictionaryValue::KeyList keys;
  known->GetKeys(keys);
  std::set<std::string> all(chosen);
  for (const auto& key : keys) all.insert(key.ToString());
  for (const auto& item : active) {
    all.insert(item.id);
    // Chromium looks up a folder's file access under its path before it has read the manifest.
    char path[PATH_MAX];
    if (realpath(item.folder.c_str(), path)) all.insert(Identifier(path, strlen(path)));
  }
  for (const auto& id : all) {
    auto entry = known->GetType(id) == VTYPE_DICTIONARY ? known->GetDictionary(id)->Copy(false)
                                                        : CefDictionaryValue::Create();
    const bool wanted = chosen.contains(id);
    const bool now = entry->GetType(scripts) == VTYPE_BOOL && entry->GetBool(scripts);
    // Chromium lets every extension from a folder read this Mac's files unless a refusal is already saved.
    const bool refused = entry->GetType(files) == VTYPE_BOOL && !entry->GetBool(files);
    if (now == wanted && refused) continue;
    entry->SetBool(scripts, wanted);
    entry->SetBool(files, false);
    known->SetDictionary(id, entry);
    changed = true;
  }
  if (!changed) return;
  auto value = CefValue::Create();
  value->SetDictionary(known);
  CefString error;
  // A failure to allow leaves scripts off. A failure to refuse still meets the manifest's lock.
  (void)preferences->SetPreference(settings, value, error);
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
