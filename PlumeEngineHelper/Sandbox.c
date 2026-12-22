// Enters Chromium's sandbox before any other library in a helper runs code.
//
// macOS shares a framework's fixed-up constant data between processes only when it is linked at launch. Loading
// it later with dlopen cost every Chromium process 12 MB. A linked framework runs its initializers before main,
// though, so the sandbox has to come earlier still. Every helper links this library first, and macOS then runs
// the function below before the initializers of Chromium and of the system frameworks it brings.
// Chromium solves it the same way with its own library, Apéritif.
//
// This code runs outside the sandbox and could keep access open for a page. Link only libSystem here.

#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static bool entered = false;

// Declared again in main.mm. A header here would make Xcode build documentation for every helper.
bool PlumeSandboxEntered(void);
bool PlumeSandboxEntered(void) { return entered; }

__attribute__((constructor)) static void EnterSandbox(int argc, char* argv[]) {
  char program[PATH_MAX];
  char path[PATH_MAX];
  uint32_t size = sizeof(program);
  if (_NSGetExecutablePath(program, &size) != 0 || !realpath(program, path)) _exit(1);
  // From Frameworks/<name>.app/Contents/MacOS/<name> up to Frameworks.
  for (int level = 0; level < 4; ++level) {
    char* slash = strrchr(path, '/');
    if (!slash) _exit(1);
    *slash = '\0';
  }
  static const char kLibrary[] = "/Chromium Embedded Framework.framework/Libraries/libcef_sandbox.dylib";
  if (strlcat(path, kLibrary, sizeof(path)) >= sizeof(path)) _exit(1);

  // The same call as CefScopedSandboxContext. The library and its context stay for the life of the process.
  void* library = dlopen(path, RTLD_LAZY | RTLD_LOCAL | RTLD_FIRST);
  if (!library) _exit(1);
  void* (*initialize)(int, char**) = (void* (*)(int, char**))dlsym(library, "cef_sandbox_initialize");
  if (!initialize || !initialize(argc, argv)) _exit(1);
  entered = true;
}
