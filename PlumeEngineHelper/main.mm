// Chromium's child processes: renderer, GPU, network, storage and other utilities.
//
// The same source builds four helper apps. Only the renderer and GPU helpers carry the JIT entitlement.
// Each helper enters Chromium's own Seatbelt sandbox before it loads the rest of the framework.

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

#include <set>
#include <string>
#include <vector>

#include "../PlumeEngine/EngineRuntime.h"
#include "../PlumeEngine/Messages.h"
#include "include/cef_app.h"
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"

namespace {

// Passes window.print() to Plume, which shows the Mac's own panel. Chromium would open one from the engine.
class PrintFunction : public CefV8Handler {
 public:
  bool Execute(const CefString&, CefRefPtr<CefV8Value>, const CefV8ValueList&, CefRefPtr<CefV8Value>& result,
               CefString&) override {
    result = CefV8Value::CreateUndefined();
    const auto context = CefV8Context::GetCurrentContext();
    const auto frame = context ? context->GetFrame() : nullptr;
    if (frame && frame->IsMain()) {
      frame->SendProcessMessage(PID_BROWSER, CefProcessMessage::Create(plume::message::kPrint));
    }
    return true;
  }

 private:
  IMPLEMENT_REFCOUNTING(PrintFunction);
};

// Adds the Global Privacy Control signal only to HTTP and HTTPS documents, matching the header the engine sends.
class HelperApp : public CefApp, public CefRenderProcessHandler {
 public:
  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override { return this; }

  void OnBrowserCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDictionaryValue> extra) override {
    if (extra && extra->GetBool("allowPeers")) direct_.insert(browser->GetIdentifier());
  }

  void OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) override {
    direct_.erase(browser->GetIdentifier());
  }

  void OnContextCreated(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        CefRefPtr<CefV8Context> context) override {
    if (!frame || !context) return;
    auto global = context->GetGlobal();
    if (!global) return;
    if (!browser || !direct_.contains(browser->GetIdentifier())) {
      // Include blank and child frames. Never run source text in a page context.
      for (auto key : {"RTCPeerConnection", "webkitRTCPeerConnection"}) {
        global->SetValue(key, CefV8Value::CreateUndefined(),
                         static_cast<cef_v8_propertyattribute_t>(V8_PROPERTY_ATTRIBUTE_READONLY |
                                                                  V8_PROPERTY_ATTRIBUTE_DONTDELETE));
      }
    }
    // Every frame gets it, or a website could reach Chromium's own panel through a child frame.
    global->SetValue("print", CefV8Value::CreateFunction("print", new PrintFunction), V8_PROPERTY_ATTRIBUTE_NONE);
    const std::string url = frame->GetURL().ToString();
    if (url.rfind("https://", 0) != 0 && url.rfind("http://", 0) != 0) return;
    auto navigator = global->GetValue("navigator");
    if (!navigator || !navigator->IsObject()) return;
    navigator->SetValue("globalPrivacyControl", CefV8Value::CreateBool(true),
                        static_cast<cef_v8_propertyattribute_t>(V8_PROPERTY_ATTRIBUTE_READONLY |
                                                                V8_PROPERTY_ATTRIBUTE_DONTDELETE));
  }

 private:
  std::set<int> direct_;
  IMPLEMENT_REFCOUNTING(HelperApp);
};

}  // namespace

int main(int argc, char* argv[]) {
  const std::string sandbox_path = plume::SandboxLibrary(plume::kHelperLevels);
  const std::string framework_path = plume::FrameworkBinary(plume::kHelperLevels);
  if (sandbox_path.empty() || framework_path.empty()) {
    return 1;
  }

  // Enter the sandbox first, exactly as CefScopedSandboxContext does, but from Plume's runtime folder.
  void* sandbox_library = dlopen(sandbox_path.c_str(), RTLD_LAZY | RTLD_LOCAL | RTLD_FIRST);
  if (!sandbox_library) {
    return 1;
  }
  auto initialize = reinterpret_cast<decltype(&cef_sandbox_initialize)>(
      dlsym(sandbox_library, "cef_sandbox_initialize"));
  auto destroy = reinterpret_cast<decltype(&cef_sandbox_destroy)>(dlsym(sandbox_library, "cef_sandbox_destroy"));
  if (!initialize || !destroy) {
    return 1;
  }
  void* sandbox = initialize(argc, argv);
  if (!sandbox) {
    return 1;
  }

  // Chromium takes the outermost .app in the path, Plume.app, as the main bundle unless it is told
  // otherwise. The browser passes the engine's bundle, and a helper adds it itself if a launch didn't.
  std::vector<char*> arguments(argv, argv + argc);
  std::string bundle_switch;
  bool has_bundle = false;
  for (int index = 1; index < argc; ++index) {
    has_bundle = has_bundle || strncmp(argv[index], "--main-bundle-path=", 19) == 0;
  }
  const std::string contents = plume::ContentsDirectory(plume::kHelperLevels);
  if (!has_bundle && !contents.empty()) {
    bundle_switch = "--main-bundle-path=" + contents.substr(0, contents.rfind('/'));
    arguments.push_back(bundle_switch.data());
  }
  arguments.push_back(nullptr);

  int code = 1;
  if (cef_load_library(framework_path.c_str())) {
    CefMainArgs main_args(static_cast<int>(arguments.size() - 1), arguments.data());
    CefRefPtr<HelperApp> app(new HelperApp);
    code = CefExecuteProcess(main_args, app.get(), nullptr);
    cef_unload_library();
  }
  destroy(sandbox);
  return code;
}
