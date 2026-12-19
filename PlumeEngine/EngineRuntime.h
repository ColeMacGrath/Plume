// Where Plume's Chromium runtime lives.
//
// The CEF framework is embedded in PlumeEngine.xpc/Contents/Frameworks by the "Embed Chromium Runtime"
// build step, which copies the copy PlumeEngine/runtime.py downloaded and verified, and signs it
// with the app's identity. It has to be inside the engine's bundle: Chromium's sandbox lets child
// processes read only that bundle. The verified extensions stay in Application Support, because
// Chromium writes its rule indexes next to them.

#ifndef PLUME_ENGINE_RUNTIME_H_
#define PLUME_ENGINE_RUNTIME_H_

#ifdef __cplusplus

#include <limits.h>
#include <mach-o/dyld.h>
#include <pwd.h>
#include <stdlib.h>
#include <unistd.h>

#include <string>
#include <vector>

#include "include/cef_version.h"

namespace plume {

inline constexpr char kFrameworkName[] = "Chromium Embedded Framework.framework";

/// The engine's data folder, ~/Library/Application Support/Plume Engine, or empty when the home folder is unknown.
inline std::string DataDirectory() {
  long size = sysconf(_SC_GETPW_R_SIZE_MAX);
  std::vector<char> buffer(size > 0 ? static_cast<size_t>(size) : 16384);
  passwd entry{};
  passwd* result = nullptr;
  if (getpwuid_r(getuid(), &entry, buffer.data(), buffer.size(), &result) != 0 || !result || !result->pw_dir) {
    return std::string();
  }
  return std::string(result->pw_dir) + "/Library/Application Support/Plume Engine";
}

/// The runtime folder for this exact CEF build, which holds the verified extensions.
inline std::string RuntimeDirectory() {
  std::string data = DataDirectory();
  return data.empty() ? data : data + "/Runtime/" + CEF_VERSION;
}

/// The engine bundle's Contents folder, found from the running executable. `levels` is how many folders
/// sit between the executable and Contents: 1 for the engine, 4 for a helper app inside Contents/Helpers.
inline std::string ContentsDirectory(int levels) {
  uint32_t size = 0;
  _NSGetExecutablePath(nullptr, &size);
  std::vector<char> path(size + 1);
  if (_NSGetExecutablePath(path.data(), &size) != 0) {
    return std::string();
  }
  char resolved[PATH_MAX];
  if (!realpath(path.data(), resolved)) {
    return std::string();
  }
  std::string folder(resolved);
  for (int level = 0; level <= levels; ++level) {
    const size_t slash = folder.rfind('/');
    if (slash == std::string::npos || slash == 0) {
      return std::string();
    }
    folder.resize(slash);
  }
  return folder;
}

/// The embedded framework bundle.
inline std::string FrameworkDirectory(int levels) {
  std::string contents = ContentsDirectory(levels);
  return contents.empty() ? contents : contents + "/Frameworks/" + kFrameworkName;
}

/// The framework's executable, which `cef_load_library` opens.
inline std::string FrameworkBinary(int levels) {
  std::string framework = FrameworkDirectory(levels);
  return framework.empty() ? framework : framework + "/Chromium Embedded Framework";
}

/// Chromium's sandbox library inside the framework.
inline std::string SandboxLibrary(int levels) {
  std::string framework = FrameworkDirectory(levels);
  return framework.empty() ? framework : framework + "/Libraries/libcef_sandbox.dylib";
}

/// Folders between the executable and Contents.
inline constexpr int kEngineLevels = 1;  // Contents/MacOS/PlumeEngine
inline constexpr int kHelperLevels = 4;  // Contents/Helpers/<name>.app/Contents/MacOS/<name>

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_ENGINE_RUNTIME_H_
