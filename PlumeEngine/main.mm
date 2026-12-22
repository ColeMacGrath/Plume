// Plume's Chromium engine: Chromium's browser process, started by the PlumeEngine XPC service.
//
// Plume.app stays in the App Sandbox. Chromium can't run inside it, so the engine runs outside the
// sandbox with the Hardened Runtime, and its renderer, GPU and utility helpers enter Chromium's own
// Seatbelt sandbox. Only Plume, signed by the same team with its exact identifier, can connect.

#import <Cocoa/Cocoa.h>
#import <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <sys/stat.h>
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>

#include <filesystem>

#include "Engine.h"
#include "EngineRuntime.h"
#include "include/cef_application_mac.h"
#include "include/cef_version.h"
#include "include/wrapper/cef_library_loader.h"

@interface EngineApplication : NSApplication <CefAppProtocol> {
 @private
  BOOL _handlingSendEvent;
}
@end

@implementation EngineApplication

- (BOOL)isHandlingSendEvent {
  return _handlingSendEvent;
}

- (void)setHandlingSendEvent:(BOOL)handlingSendEvent {
  _handlingSendEvent = handlingSendEvent;
}

- (void)sendEvent:(NSEvent*)event {
  CefScopedSendingEvent sendingEvent;
  [super sendEvent:event];
}

@end

namespace {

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

/// The same tree digest as PlumeEngine/runtime.py: every file's path and SHA-256, sorted,
/// skipping the _metadata folder where Chromium keeps its own rule indexes. Empty on any surprise.
std::string TreeDigest(NSURL* folder) {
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
    struct stat info{};
    if (![values[NSURLIsRegularFileKey] boolValue] || lstat(item.fileSystemRepresentation, &info) != 0 ||
        !S_ISREG(info.st_mode) || info.st_nlink != 1 || info.st_size > (64LL << 20) || lines.size() >= 32768) {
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

// Keep a stable extension identity per profile family. Only the process holding the
// directory lock can regenerate the Chromium indexes for this launch.
struct ExtensionSession {
  int lock = -1;
  std::filesystem::path directory;
  ~ExtensionSession() {
    if (lock < 0) return;
    std::error_code ignored;
    if (!directory.empty()) std::filesystem::remove_all(directory, ignored);
    close(lock);
  }

  bool Open(const std::filesystem::path& profiles) {
    const int fd = open(profiles.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return false;
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
      close(fd);
      return false;
    }
    lock = fd;
    directory = profiles / ".plume-extensions";
    std::error_code failure;
    std::filesystem::remove_all(directory, failure);
    return !failure && mkdir(directory.c_str(), 0700) == 0;
  }
};

/// Regenerates writable caches from fully verified input. Never reuse existing metadata.
bool SeedExtension(NSBundle* engine, NSURL* source, NSURL* folder, NSString* name, const std::string& expected) {
  NSFileManager* files = NSFileManager.defaultManager;
  NSURL* app = engine.bundleURL;
  for (int i = 0; i < 6; ++i) app = app.URLByDeletingLastPathComponent;
  NSURL* seeds = [app URLByAppendingPathComponent:@"Contents/Resources/PlumeExtensions" isDirectory:YES];
  if ([files fileExistsAtPath:seeds.path]) source = [seeds URLByAppendingPathComponent:name isDirectory:YES];
  if (TreeDigest(source) != expected || mkdir(folder.fileSystemRepresentation, 0700) != 0) return false;
  NSArray<NSURL*>* contents = [files contentsOfDirectoryAtURL:source includingPropertiesForKeys:nil options:0 error:nil];
  if (!contents) return false;
  for (NSURL* file in contents) {
    if ([file.lastPathComponent isEqualToString:@"_metadata"]) continue;
    NSURL* copy = [folder URLByAppendingPathComponent:file.lastPathComponent];
    if (![files copyItemAtURL:file toURL:copy error:nil]) return false;
  }
  return ![files fileExistsAtPath:[folder URLByAppendingPathComponent:@"_metadata"].path] &&
         TreeDigest(folder) == expected;
}

/// The extensions to load: each one pinned in the engine's signed Runtime.json whose files still match.
/// Returns nothing when Runtime.json names another CEF version than the engine was built with.
std::optional<std::string> TrustedExtensions(NSBundle* bundle, const std::string& root, NSURL* staging) {
  NSURL* manifestURL = [bundle URLForResource:@"Runtime" withExtension:@"json"];
  NSData* data = manifestURL ? [NSData dataWithContentsOfURL:manifestURL] : nil;
  NSDictionary* manifest = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![manifest isKindOfClass:[NSDictionary class]] ||
      ![manifest[@"cef"][@"version"] isEqual:@CEF_VERSION]) {
    return std::nullopt;
  }
  std::string list;
  NSURL* extensions = [NSURL fileURLWithPath:@((root + "/Extensions").c_str()) isDirectory:YES];
  for (NSDictionary* extension in manifest[@"extensions"]) {
    NSString* name = extension[@"name"];
    NSString* tree = extension[@"tree"];
    if (![name isKindOfClass:[NSString class]] || ![tree isKindOfClass:[NSString class]] ||
        !name.length || [name containsString:@"/"] || [name containsString:@","] || [name hasPrefix:@"."]) {
      return std::nullopt;
    }
    NSURL* source = [extensions URLByAppendingPathComponent:name isDirectory:YES];
    NSURL* folder = [staging URLByAppendingPathComponent:name isDirectory:YES];
    if (![folder.path containsString:@","] && SeedExtension(bundle, source, folder, name, tree.UTF8String)) {
      list += (list.empty() ? "" : ",") + std::string(folder.path.fileSystemRepresentation);
    } else {
      return std::nullopt;
    }
  }
  if (list.empty()) return std::nullopt;
  // Pin both the isolated preview check and the main-document microphone status adapter.
  // A damaged bundle disables both. The engine still enforces every device decision.
  NSURL* preview = [bundle URLForResource:@"Preview" withExtension:@"bundle"];
  if (preview && ![preview.path containsString:@","] &&
      TreeDigest(preview) == "b381e3d00e7ceae79ffe49fa7db029cfcb0649cc6feec5961fdd2f0fbcc8d13f") {
    list += "," + std::string(preview.path.fileSystemRepresentation);
  }
  return list;
}

/// Deletes the profiles of spaces removed while their profile was open.
void RemovePendingProfiles(const std::filesystem::path& profiles) {
  std::error_code error;
  const auto removed = profiles / ".removed";
  if (std::filesystem::symlink_status(removed, error).type() != std::filesystem::file_type::directory) return;
  std::filesystem::directory_iterator it(removed, error);
  while (!error && it != std::filesystem::directory_iterator{}) {
    const auto marker = it->path();
    it.increment(error);
    const auto name = marker.filename().string();
    struct stat info{};
    if (!plume::IsSpaceIdentifier(name) || lstat(marker.c_str(), &info) != 0 || !S_ISREG(info.st_mode) ||
        info.st_uid != geteuid() || info.st_size != 0 || info.st_nlink != 1) continue;
    std::error_code failure;
    std::filesystem::remove_all(profiles / name, failure);
    if (!failure) std::filesystem::remove(marker, failure);
  }
}

/// The Mac's first language and its base, such as `es-MX,es`.
///
/// A longer list would answer no extra question for a site, but would make the Mac easier to recognize.
std::string PreferredLanguage() {
  NSLocale* locale = [NSLocale localeWithLocaleIdentifier:NSLocale.preferredLanguages.firstObject ?: @"en-US"];
  const std::string language = locale.languageCode.UTF8String ?: "en";
  NSString* region = locale.regionCode;
  // Websites expect Chinese by region, not by script.
  if (language == "zh" && !region) region = [locale.scriptCode isEqualToString:@"Hant"] ? @"TW" : @"CN";
  return region ? language + "-" + region.UTF8String + "," + language : language;
}

}  // namespace

int main(int argc, char* argv[]) {
  @autoreleasepool {
    [EngineApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

    NSBundle* bundle = [NSBundle mainBundle];
    NSString* client = [bundle objectForInfoDictionaryKey:@"PlumeClientIdentifier"];
    NSString* service = [bundle objectForInfoDictionaryKey:@"PlumeServiceIdentifier"];
    const std::string root = plume::RuntimeDirectory();
    const std::string framework = plume::FrameworkDirectory(plume::kEngineLevels);
    // The framework is sealed in the engine's signature, and library validation only loads code
    // signed by the same team. Without it the engine exits and Plume reports that Chromium can't start.
    if (client.length == 0 || service.length == 0 || root.empty() || framework.empty() ||
        !cef_load_library(plume::FrameworkBinary(plume::kEngineLevels).c_str())) {
      return 1;
    }

    const std::filesystem::path engine_data = plume::DataDirectory();
    const std::filesystem::path profiles =
        engine_data / ([client hasSuffix:@".debug"] ? "Debug Profiles" : "Profiles");
    std::error_code error;
    if (engine_data.empty()) return 1;
    for (const auto& directory : {engine_data, profiles}) {
      std::filesystem::create_directories(directory, error);
      struct stat info{};
      if (error || lstat(directory.c_str(), &info) != 0 || !S_ISDIR(info.st_mode) ||
          info.st_uid != geteuid() || chmod(directory.c_str(), 0700) != 0) return 1;
    }
    NSURL* profileURL = [NSURL fileURLWithFileSystemRepresentation:profiles.c_str() isDirectory:YES relativeToURL:nil];
    if (![profileURL setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil]) return 1;
    ExtensionSession extensions;
    if (!extensions.Open(profiles)) return 1;
    RemovePendingProfiles(profiles);

    const std::optional<std::string> extension_list = TrustedExtensions(bundle, root,
        [profileURL URLByAppendingPathComponent:@".plume-extensions" isDirectory:YES]);
    if (!extension_list) {
      return 1;
    }

    CefMainArgs main_args(argc, argv);
    CefSettings settings;
    settings.no_sandbox = false;
    settings.windowless_rendering_enabled = true;
    settings.persist_session_cookies = false;
    // Chromium's log can include addresses and page details, so it stays off.
    settings.log_severity = LOGSEVERITY_DISABLE;
    settings.background_color = 0xFFFFFFFF;
    CefString(&settings.accept_language_list) = PreferredLanguage();
    // Chromium otherwise takes the outermost .app in the path, which is Plume.app, as its main bundle.
    CefString(&settings.main_bundle_path) = bundle.bundlePath.fileSystemRepresentation;
    CefString(&settings.root_cache_path) = profiles.string();
    // Chromium keeps the key that encrypts cookies and saved data in the login keychain (AES-128,
    // Chromium's choice). Debug builds use their own item, as they use their own data.
    NSString* keychain = [bundle objectForInfoDictionaryKey:@"PlumeKeychainService"];
    if (keychain.length > 0) {
      CefString(&settings.keychain_service_name) = keychain.UTF8String;
      CefString(&settings.keychain_account_name) = keychain.UTF8String;
    }

    CefRefPtr<plume::EngineApp> app(new plume::EngineApp(*extension_list));
    if (!CefInitialize(main_args, settings, app.get(), nullptr)) {
      cef_unload_library();
      return 1;
    }
    if (!plume::Engine::Shared().Listen(service.UTF8String, client.UTF8String, profiles.string())) {
      CefShutdown();
      cef_unload_library();
      return 1;
    }
    CefRunMessageLoop();
    plume::Engine::Shared().ReleaseContexts();
    CefShutdown();
    cef_unload_library();
  }
  return 0;
}
