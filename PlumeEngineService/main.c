// The XPC service Plume connects to. It replaces itself with Plume Engine.app, the Chromium browser
// process, which then accepts Plume's connection under this service's name.
//
// Chromium needs its main bundle to be an .app with the framework and the renderer and GPU helpers in
// Contents/Frameworks, and its sandbox lets child processes read only that bundle. An XPC service's
// bundle is an .xpc, so the engine lives in an app nested here and exec keeps the same launchd job.

#include <limits.h>
#include <mach-o/dyld.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(void) {
  char executable[PATH_MAX];
  uint32_t size = sizeof executable;
  char resolved[PATH_MAX];
  if (_NSGetExecutablePath(executable, &size) != 0 || !realpath(executable, resolved)) {
    return 1;
  }
  // .../PlumeEngine.xpc/Contents/MacOS/PlumeEngine → .../PlumeEngine.xpc/Contents
  for (int level = 0; level < 2; ++level) {
    char* slash = strrchr(resolved, '/');
    if (!slash || slash == resolved) {
      return 1;
    }
    *slash = '\0';
  }
  char engine[PATH_MAX];
  int length = snprintf(engine, sizeof engine, "%s/Helpers/Plume Engine.app/Contents/MacOS/Plume Engine", resolved);
  if (length < 0 || (size_t)length >= sizeof engine) {
    return 1;
  }
  char* const arguments[] = {engine, NULL};
  execv(engine, arguments);
  return 1;
}
