// Chromium's child processes: renderer, GPU, network, storage and other utilities.
//
// The same source builds four helper apps. Only the renderer and GPU helpers carry the JIT entitlement.
// Each helper enters Chromium's own Seatbelt sandbox before it loads the rest of the framework.

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

#include <algorithm>
#include <functional>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "../PlumeEngine/EngineRuntime.h"
#include "../PlumeEngine/LoginScript.h"
#include "../PlumeEngine/PasskeyScript.h"
#include "../PlumeEngine/Messages.h"
#include "include/cef_app.h"
#include "include/cef_sandbox_mac.h"
#include "include/cef_task.h"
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

using plume::message::kLogin;

// Runs one of Plume's fixed login rules. The result is only valid inside `use`.
void RunLogin(CefRefPtr<CefFrame> frame, const char* rule, const CefV8ValueList& arguments,
              const std::function<void(CefRefPtr<CefV8Value>)>& use) {
  if (!frame || !frame->IsValid() || !frame->IsMain() || frame->GetURL().ToString().rfind("https://", 0) != 0) return;
  const auto context = frame->GetV8Context();
  if (!context || !context->Enter()) return;
  CefRefPtr<CefV8Value> rules, result;
  CefRefPtr<CefV8Exception> error;
  if (context->Eval(plume::kLoginScript, "plume:login", 1, rules, error) && rules && rules->IsObject()) {
    const auto function = rules->GetValue(rule);
    if (function && function->IsFunction()) result = function->ExecuteFunction(rules, arguments);
  }
  use(result);
  context->Exit();
}

CefRefPtr<CefProcessMessage> LoginMessage(const char* kind) {
  auto message = CefProcessMessage::Create(kLogin);
  message->GetArgumentList()->SetString(0, kind);
  return message;
}

// Reports where the focused login field is. The page could forge these numbers, so Plume checks them again.
void FindLogin(CefRefPtr<CefFrame> frame) {
  RunLogin(frame, "find", {}, [&](CefRefPtr<CefV8Value> found) {
    const bool usable = found && found->IsArray() && found->GetArrayLength() == 6;
    auto message = LoginMessage(usable ? "found" : "gone");
    auto list = message->GetArgumentList();
    for (int index = 0; usable && index < 6; ++index) {
      const auto value = found->GetValue(index);
      if (!value) return;
      if (index < 4) list->SetDouble(index + 1, value->IsInt() || value->IsDouble() ? value->GetDoubleValue() : -1e9);
      else list->SetBool(index + 1, value->IsBool() && value->GetBoolValue());
    }
    frame->SendProcessMessage(PID_BROWSER, message);
  });
}

// Reads the submitted login once, because the person pressed Return or clicked after typing it.
void CollectLogin(CefRefPtr<CefFrame> frame) {
  RunLogin(frame, "collect", {}, [&](CefRefPtr<CefV8Value> typed) {
    if (!typed || !typed->IsArray() || typed->GetArrayLength() != 3) return;
    auto message = LoginMessage("typed");
    for (int index = 0; index < 3; ++index) {
      const auto text = typed->GetValue(index);
      if (!text || !text->IsString()) return;
      message->GetArgumentList()->SetString(index + 1, text->GetStringValue());
    }
    frame->SendProcessMessage(PID_BROWSER, message);
  });
}

void AnswerLogin(CefRefPtr<CefFrame> frame, const char* rule, const std::string& id, const CefV8ValueList& arguments) {
  RunLogin(frame, rule, arguments, [&](CefRefPtr<CefV8Value> result) {
    auto message = LoginMessage("answer");
    message->GetArgumentList()->SetString(1, id);
    message->GetArgumentList()->SetBool(2, result && result->IsBool() && result->GetBoolValue());
    frame->SendProcessMessage(PID_BROWSER, message);
  });
}

class FindLoginTask : public CefTask {
 public:
  explicit FindLoginTask(CefRefPtr<CefFrame> frame) : frame_(frame) {}
  void Execute() override { FindLogin(frame_); }

 private:
  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(FindLoginTask);
};

using plume::message::kPasskey;

// Sends one passkey call to Plume and gives the page a promise for the answer.
class PasskeyCalls : public CefV8Handler {
 public:
  bool Execute(const CefString&, CefRefPtr<CefV8Value>, const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& result, CefString&) override {
    const auto context = CefV8Context::GetCurrentContext();
    const auto frame = context ? context->GetFrame() : nullptr;
    if (!frame || !frame->IsMain() || arguments.size() != 1 || !arguments[0]->IsString()) return false;
    const auto text = arguments[0]->GetStringValue();
    // A page has one or two calls open. More would only be an attempt to use up memory.
    if (text.length() > plume::message::kMaxPasskeyBytes || waiting_.size() >= 32) return false;
    auto id = std::to_string(arc4random()) + "-" + std::to_string(arc4random()) + "-" + std::to_string(++count_);
    result = CefV8Value::CreatePromise();
    waiting_[id] = {context, result};
    auto message = CefProcessMessage::Create(kPasskey);
    message->GetArgumentList()->SetString(0, id);
    message->GetArgumentList()->SetString(1, text);
    message->GetArgumentList()->SetBool(2, Active(context));
    frame->SendProcessMessage(PID_BROWSER, message);
    return true;
  }

  void Answer(const std::string& id, const CefString& text) {
    const auto found = waiting_.find(id);
    if (found == waiting_.end()) return;
    const auto call = found->second;
    waiting_.erase(found);
    if (!call.context->IsValid() || !call.context->Enter()) return;
    call.promise->ResolvePromise(CefV8Value::CreateString(text));
    call.context->Exit();
  }

  void Release(CefRefPtr<CefV8Context> context) {
    std::erase_if(waiting_, [&](const auto& call) { return call.second.context->IsSame(context); });
  }

 private:
  struct Call {
    CefRefPtr<CefV8Context> context;
    CefRefPtr<CefV8Value> promise;
  };

  // Only decides whether Plume waits before asking again. The page could change the answer.
  static bool Active(CefRefPtr<CefV8Context> context) {
    auto value = context->GetGlobal();
    for (auto key : {"navigator", "userActivation", "isActive"}) {
      if (!value || !value->IsObject()) return false;
      value = value->GetValue(key);
    }
    return value && value->IsBool() && value->GetBoolValue();
  }

  std::map<std::string, Call> waiting_;
  uint64_t count_ = 0;
  IMPLEMENT_REFCOUNTING(PasskeyCalls);
};

using plume::message::kPlayback;

// Notices when Chromium can't give a page the protected playback it asked for.
//
// The page always gets Chromium's own promise. Plume learns only that a refusal happened, never what was asked. A page
// can fake or hide one, so Plume uses it for nothing but an offer to try WebKit.
class PlaybackRequests : public CefV8Handler {
 public:
  void Watch(CefRefPtr<CefV8Context> context, CefRefPtr<CefV8Value> navigator) {
    const auto owner = navigator->GetValue("__proto__");
    const auto original = owner && owner->IsObject() ? owner->GetValue(kMethod) : nullptr;
    if (!original || !original->IsFunction()) return;
    if (owner->SetValue(kMethod, CefV8Value::CreateFunction(kMethod, this), V8_PROPERTY_ATTRIBUTE_NONE)) {
      watched_.push_back({context, original});
    }
  }

  void Release(CefRefPtr<CefV8Context> context) {
    std::erase_if(watched_, [&](const auto& page) { return page.context->IsSame(context); });
  }

  bool Execute(const CefString&, CefRefPtr<CefV8Value> object, const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& result, CefString& exception) override {
    const auto context = CefV8Context::GetCurrentContext();
    const auto page = std::find_if(watched_.begin(), watched_.end(),
                                   [&](const auto& item) { return context && item.context->IsSame(context); });
    if (page == watched_.end()) return false;
    const auto original = page->original;
    result = original->ExecuteFunction(object, arguments);
    if (!result) {
      const auto error = original->GetException();
      exception = error ? error->GetMessage() : CefString("The request failed.");
      original->ClearException();
      return true;
    }
    if (!Protected(arguments) || !result->IsPromise()) return true;
    const auto then = result->GetValue("then");
    if (then && then->IsFunction()) {
      // Chromium stops the process for a function without a name.
      then->ExecuteFunction(result,
                            {CefV8Value::CreateUndefined(), CefV8Value::CreateFunction("refused", new Refusal)});
    }
    return true;
  }

 private:
  static constexpr char kMethod[] = "requestMediaKeySystemAccess";

  class Refusal : public CefV8Handler {
   public:
    bool Execute(const CefString&, CefRefPtr<CefV8Value>, const CefV8ValueList& arguments,
                 CefRefPtr<CefV8Value>& result, CefString&) override {
      result = CefV8Value::CreateUndefined();
      const auto error = arguments.empty() ? nullptr : arguments[0];
      const auto name = error && error->IsObject() ? error->GetValue("name") : nullptr;
      // A frame that isn't allowed to ask gets another error, and would get it in WebKit too.
      if (!name || !name->IsString() || name->GetStringValue() != "NotSupportedError") return true;
      const auto context = CefV8Context::GetCurrentContext();
      const auto frame = context ? context->GetFrame() : nullptr;
      if (frame && frame->IsValid()) frame->SendProcessMessage(PID_BROWSER, CefProcessMessage::Create(kPlayback));
      return true;
    }

   private:
    IMPLEMENT_REFCOUNTING(Refusal);
  };

  // Clear Key isn't copy protection, so it never leads to a question.
  static bool Protected(const CefV8ValueList& arguments) {
    if (arguments.empty() || !arguments[0]->IsString()) return false;
    const std::string system = arguments[0]->GetStringValue();
    for (auto name : {"com.widevine.alpha", "com.apple.fps", "com.microsoft.playready"}) {
      if (system.starts_with(name)) return true;
    }
    return false;
  }

  struct Page {
    CefRefPtr<CefV8Context> context;
    CefRefPtr<CefV8Value> original;
  };

  std::vector<Page> watched_;
  IMPLEMENT_REFCOUNTING(PlaybackRequests);
};

// Adds the Global Privacy Control signal only to HTTP and HTTPS documents, matching the header the engine sends.
class HelperApp : public CefApp, public CefRenderProcessHandler, public CefLoadHandler {
 public:
  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }

  // Runs once a document commits, before its first script. A new context doesn't have the passkey classes yet.
  void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, TransitionType) override {
    if (!browser || !frame || !frame->IsMain() || !passkeys_.contains(browser->GetIdentifier()) ||
        frame->GetURL().ToString().rfind("https://", 0) != 0) {
      return;
    }
    const auto context = frame->GetV8Context();
    if (!context || !context->Enter()) return;
    CefRefPtr<CefV8Value> install;
    CefRefPtr<CefV8Exception> error;
    if (context->Eval(plume::kPasskeyScript, "plume:passkey", 1, install, error) && install && install->IsFunction()) {
      install->ExecuteFunction(nullptr, {CefV8Value::CreateFunction("send", calls_)});
    }
    context->Exit();
  }

  void OnBrowserCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDictionaryValue> extra) override {
    if (extra && extra->GetBool("allowPeers")) direct_.insert(browser->GetIdentifier());
    if (extra && extra->GetBool("passkeys")) passkeys_.insert(browser->GetIdentifier());
  }

  void OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) override {
    direct_.erase(browser->GetIdentifier());
    fields_.erase(browser->GetIdentifier());
    passkeys_.erase(browser->GetIdentifier());
  }

  void OnContextReleased(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefV8Context> context) override {
    calls_->Release(context);
    playback_->Release(context);
  }

  void OnFocusedNodeChanged(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                            CefRefPtr<CefDOMNode> node) override {
    if (!browser || !frame || !frame->IsMain()) return;
    const bool input = node && node->IsElement() && node->IsEditable() && node->GetElementTagName() == "INPUT";
    if (input) {
      fields_.insert(browser->GetIdentifier());
      // Filling moves the focus itself, which must not offer the login again.
      if (filling_) return;
      // Chromium may be in the middle of a layout here, so the rules run right after it.
      CefPostTask(TID_RENDERER, new FindLoginTask(frame));
    } else if (fields_.erase(browser->GetIdentifier())) {
      frame->SendProcessMessage(PID_BROWSER, LoginMessage("gone"));
    }
  }

  bool OnProcessMessageReceived(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, CefProcessId source,
                                CefRefPtr<CefProcessMessage> message) override {
    if (source != PID_BROWSER || !message) return false;
    const auto list = message->GetArgumentList();
    if (message->GetName() == kPasskey) {
      calls_->Answer(list->GetString(0), list->GetString(1));
      return true;
    }
    if (message->GetName() != kLogin) return false;
    const std::string kind = list->GetString(0);
    if (kind == "find") {
      FindLogin(frame);
    } else if (kind == "collect") {
      CollectLogin(frame);
    } else if (kind == "asks") {
      AnswerLogin(frame, "asks", list->GetString(1), {});
    } else if (kind == "fill") {
      const auto context = frame ? frame->GetV8Context() : nullptr;
      if (!context || !context->Enter()) return true;
      const CefV8ValueList login = {CefV8Value::CreateString(list->GetString(2)),
                                    CefV8Value::CreateString(list->GetString(3)),
                                    CefV8Value::CreateString(list->GetString(4))};
      filling_ = true;
      AnswerLogin(frame, "fill", list->GetString(1), login);
      filling_ = false;
      context->Exit();
    }
    return true;
  }

  void OnContextCreated(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        CefRefPtr<CefV8Context> context) override {
    if (!frame || !context) return;
    auto global = context->GetGlobal();
    if (!global) return;
    if (!browser || !direct_.contains(browser->GetIdentifier())) {
      // Include blank and child frames. Only the fixed login and passkey scripts run source text in a page.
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
    playback_->Watch(context, navigator);
  }

 private:
  std::set<int> direct_;
  // Browsers whose focus is in a text field of the main document.
  std::set<int> fields_;
  // Browsers whose websites may ask Plume for passkeys.
  std::set<int> passkeys_;
  CefRefPtr<PasskeyCalls> calls_ = new PasskeyCalls;
  CefRefPtr<PlaybackRequests> playback_ = new PlaybackRequests;
  bool filling_ = false;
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
