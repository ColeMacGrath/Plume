// Plume's Chromium engine: Chromium's browser process, started by the PlumeEngine XPC service.
//
// Plume.app stays in the App Sandbox. Chromium can't run inside it, so the engine runs outside the
// sandbox with the Hardened Runtime, and its renderer, GPU and utility helpers enter Chromium's own
// Seatbelt sandbox. Only Plume, signed by the same team with its exact identifier, can connect.

#import <Cocoa/Cocoa.h>
#import <CommonCrypto/CommonDigest.h>

#include <algorithm>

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
  NSArray<NSURLResourceKey>* keys = @[ NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey, NSURLIsDirectoryKey ];
  NSDirectoryEnumerator<NSURL*>* walker = [files enumeratorAtURL:folder
                                      includingPropertiesForKeys:keys
                                                         options:0
                                                    errorHandler:nil];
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
    if (![values[NSURLIsRegularFileKey] boolValue]) {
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

/// Distributed builds carry the reviewed starter files under the outer app signature. Give
/// Chromium a writable metadata directory without ever loading an unchecked or partial copy.
bool SeedExtension(NSBundle* engine, NSURL* folder, NSString* name, const std::string& expected) {
  NSFileManager* files = NSFileManager.defaultManager;
  if ([files fileExistsAtPath:folder.path]) return true;
  // Plume.app/Contents/XPCServices/PlumeEngine.xpc/Contents/Helpers/Plume Engine.app
  NSURL* app = engine.bundleURL;
  for (int i = 0; i < 6; ++i) app = app.URLByDeletingLastPathComponent;
  NSURL* seeds = [app URLByAppendingPathComponent:@"Contents/Resources/PlumeExtensions" isDirectory:YES];
  NSURL* source = [seeds URLByAppendingPathComponent:name isDirectory:YES];
  if (![files fileExistsAtPath:source.path] || TreeDigest(source) != expected) return false;
  NSURL* parent = folder.URLByDeletingLastPathComponent;
  if (![files createDirectoryAtURL:parent withIntermediateDirectories:YES
                        attributes:@{NSFilePosixPermissions: @0700} error:nil]) return false;
  NSURL* stage = [parent URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
  if (![files copyItemAtURL:source toURL:stage error:nil]) return false;
  if (TreeDigest(stage) == expected && [files moveItemAtURL:stage toURL:folder error:nil]) return true;
  [files removeItemAtURL:stage error:nil];
  return false;
}

/// The extensions to load: each one pinned in the engine's signed Runtime.json whose files still match.
/// Returns nothing when Runtime.json names another CEF version than the engine was built with.
std::optional<std::string> TrustedExtensions(NSBundle* bundle, const std::string& root) {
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
        [name containsString:@"/"] || [name hasPrefix:@"."]) {
      return std::nullopt;
    }
    NSURL* folder = [extensions URLByAppendingPathComponent:name isDirectory:YES];
    if (SeedExtension(bundle, folder, name, tree.UTF8String) &&
        TreeDigest(folder) == std::string(tree.UTF8String)) {
      list += (list.empty() ? "" : ",") + std::string(folder.path.fileSystemRepresentation);
    } else {
      return std::nullopt;
    }
  }
  if (list.empty()) return std::nullopt;
  // Only the bundled, pinned isolated script may answer a one-use tab preview check.
  // If its bundle is absent or damaged the page still works, without a preview.
  NSURL* preview = [bundle URLForResource:@"Preview" withExtension:@"bundle"];
  if (preview && ![preview.path containsString:@","] &&
      TreeDigest(preview) == "0e68ec9678596fb9a900dde90b67339fd0ad5824cf18f309c55e10e56dacea0f") {
    list += "," + std::string(preview.path.fileSystemRepresentation);
  }
  return list;
}

/// Deletes the profiles of spaces removed while their profile was open.
void RemovePendingProfiles(const std::filesystem::path& profiles) {
  std::error_code error;
  const auto removed = profiles / ".removed";
  for (const auto& entry : std::filesystem::directory_iterator(removed, error)) {
    const auto name = entry.path().filename();
    std::filesystem::remove_all(profiles / name, error);
    std::filesystem::remove(entry.path(), error);
  }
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
    std::filesystem::create_directories(profiles, error);
    std::filesystem::permissions(engine_data, std::filesystem::perms::owner_all,
                                 std::filesystem::perm_options::replace, error);
    RemovePendingProfiles(profiles);

    const std::optional<std::string> extension_list = TrustedExtensions(bundle, root);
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
