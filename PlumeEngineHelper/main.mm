// Chromium's child processes: renderer, GPU, network, storage and other utilities.
//
// The same source builds four helper apps. Only the renderer and GPU helpers carry the JIT entitlement.
// Each helper enters Chromium's own Seatbelt sandbox before the framework runs any code. See Sandbox.c.

#include <stdio.h>
#include <string.h>

#include <algorithm>
#include <functional>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "../PlumeEngine/EngineRuntime.h"
#include "../PlumeEngine/LocationScript.h"
#include "../PlumeEngine/LoginScript.h"
#include "../PlumeEngine/PasskeyScript.h"
#include "../PlumeEngine/PullScript.h"
#include "../PlumeEngine/Messages.h"
#include "include/cef_app.h"
#include "include/cef_task.h"
#include "include/wrapper/cef_library_loader.h"

/// Whether this process entered Chromium's sandbox when it launched. Sandbox.c defines it.
extern "C" bool PlumeSandboxEntered(void);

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

// The rules of the document that asked last. They remember which fields Plume offered to fill, so another document
// or a second offer starts again.
struct LoginRules {
  CefRefPtr<CefV8Context> context;
  CefRefPtr<CefV8Value> rules;
};
LoginRules& Rules() {
  // Never destroyed, because Chromium ends this process without waiting for it.
  static auto* rules = new LoginRules;
  return *rules;
}

// Runs one of Plume's fixed login rules. The result is only valid inside `use`.
void RunLogin(CefRefPtr<CefFrame> frame, const char* rule, const CefV8ValueList& arguments,
              const std::function<void(CefRefPtr<CefV8Value>)>& use) {
  if (!frame || !frame->IsValid() || !frame->IsMain() || frame->GetURL().ToString().rfind("https://", 0) != 0) return;
  const auto context = frame->GetV8Context();
  if (!context || !context->Enter()) return;
  CefRefPtr<CefV8Value> result;
  auto& kept = Rules();
  if (!kept.context || !kept.context->IsSame(context)) {
    CefRefPtr<CefV8Value> rules;
    CefRefPtr<CefV8Exception> error;
    kept = {};
    if (context->Eval(plume::kLoginScript, "plume:login", 1, rules, error) && rules && rules->IsObject()) {
      kept = {context, rules};
    }
  }
  if (const auto rules = kept.rules) {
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

// Returns the page's one answer to a pull, with the number of the question.
class PullAnswer : public CefV8Handler {
 public:
  explicit PullAnswer(int question) : question_(question) {}

  // Runs Plume's fixed function in a main document. The place is a part of the window from 0 to 1.
  static void Ask(CefRefPtr<CefFrame> frame, CefRefPtr<CefListValue> question) {
    const auto context = frame && frame->IsMain() ? frame->GetV8Context() : nullptr;
    if (!context || !context->Enter()) return;
    CefRefPtr<CefV8Value> ask;
    CefRefPtr<CefV8Exception> error;
    if (context->Eval(plume::kPullScript, "plume:pull", 1, ask, error) && ask && ask->IsFunction()) {
      ask->ExecuteFunction(nullptr, {CefV8Value::CreateDouble(question->GetDouble(1)),
                                     CefV8Value::CreateDouble(question->GetDouble(2)),
                                     CefV8Value::CreateFunction("send", new PullAnswer(question->GetInt(0)))});
    }
    context->Exit();
  }

  bool Execute(const CefString&, CefRefPtr<CefV8Value>, const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& result, CefString&) override {
    result = CefV8Value::CreateUndefined();
    const auto context = CefV8Context::GetCurrentContext();
    const auto frame = context ? context->GetFrame() : nullptr;
    if (std::exchange(answered_, true) || !frame || !frame->IsMain() || arguments.size() != 1) return true;
    auto message = CefProcessMessage::Create(plume::message::kPull);
    message->GetArgumentList()->SetInt(0, question_);
    message->GetArgumentList()->SetBool(1, arguments[0]->IsBool() && arguments[0]->GetBoolValue());
    frame->SendProcessMessage(PID_BROWSER, message);
    return true;
  }

 private:
  const int question_;
  bool answered_ = false;
  IMPLEMENT_REFCOUNTING(PullAnswer);
};

using plume::message::kLocation;

// Tells Plume when a document needs the position, and hands each answer to that document's own function.
class LocationCalls : public CefV8Handler {
 public:
  // Runs Plume's fixed function in an entered context of a main document.
  void Install(CefRefPtr<CefV8Context> context) {
    CefRefPtr<CefV8Value> install;
    CefRefPtr<CefV8Exception> error;
    if (!context->Eval(plume::kLocationScript, "plume:location", 1, install, error) || !install ||
        !install->IsFunction()) {
      return;
    }
    const auto receive = install->ExecuteFunction(nullptr, {CefV8Value::CreateFunction("send", this)});
    if (!receive || !receive->IsFunction()) return;
    documents_[std::to_string(arc4random()) + "-" + std::to_string(arc4random()) + "-" + std::to_string(++count_)] =
        {context, receive};
  }

  bool Execute(const CefString&, CefRefPtr<CefV8Value>, const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& result, CefString&) override {
    const auto context = CefV8Context::GetCurrentContext();
    const auto frame = context ? context->GetFrame() : nullptr;
    if (!frame || !frame->IsMain() || arguments.size() != 2 || !arguments[0]->IsBool() || !arguments[1]->IsBool()) {
      return false;
    }
    result = CefV8Value::CreateUndefined();
    for (const auto& [id, document] : documents_) {
      if (!document.context->IsSame(context)) continue;
      auto message = CefProcessMessage::Create(kLocation);
      message->GetArgumentList()->SetString(0, id);
      message->GetArgumentList()->SetBool(1, arguments[0]->GetBoolValue());
      message->GetArgumentList()->SetBool(2, arguments[1]->GetBoolValue());
      frame->SendProcessMessage(PID_BROWSER, message);
      break;
    }
    return true;
  }

  void Answer(CefRefPtr<CefListValue> list) {
    const auto found = documents_.find(list->GetString(0));
    if (found == documents_.end()) return;
    const auto document = found->second;
    if (!document.context->IsValid() || !document.context->Enter()) return;
    CefV8ValueList values = {CefV8Value::CreateString(list->GetString(1))};
    for (size_t index = 2; index < list->GetSize(); ++index) {
      values.push_back(list->GetType(index) == VTYPE_DOUBLE ? CefV8Value::CreateDouble(list->GetDouble(index))
                                                            : CefV8Value::CreateNull());
    }
    document.receive->ExecuteFunction(nullptr, values);
    document.context->Exit();
  }

  void Release(CefRefPtr<CefV8Context> context) {
    std::erase_if(documents_, [&](const auto& item) { return item.second.context->IsSame(context); });
  }

 private:
  struct Document {
    CefRefPtr<CefV8Context> context;
    CefRefPtr<CefV8Value> receive;
  };

  std::map<std::string, Document> documents_;
  uint64_t count_ = 0;
  IMPLEMENT_REFCOUNTING(LocationCalls);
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
    if (!browser || !frame || !frame->IsMain() || frame->GetURL().ToString().rfind("https://", 0) != 0) return;
    const bool passkeys = passkeys_.contains(browser->GetIdentifier());
    const bool location = located_.contains(browser->GetIdentifier());
    if (!passkeys && !location) return;
    const auto context = frame->GetV8Context();
    if (!context || !context->Enter()) return;
    CefRefPtr<CefV8Value> install;
    CefRefPtr<CefV8Exception> error;
    if (passkeys && context->Eval(plume::kPasskeyScript, "plume:passkey", 1, install, error) && install &&
        install->IsFunction()) {
      install->ExecuteFunction(nullptr, {CefV8Value::CreateFunction("send", calls_)});
    }
    if (location) places_->Install(context);
    context->Exit();
  }

  void OnBrowserCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDictionaryValue> extra) override {
    if (extra && extra->GetBool("allowPeers")) direct_.insert(browser->GetIdentifier());
    if (extra && extra->GetBool("passkeys")) passkeys_.insert(browser->GetIdentifier());
    if (extra && extra->GetBool("location")) located_.insert(browser->GetIdentifier());
  }

  void OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) override {
    direct_.erase(browser->GetIdentifier());
    fields_.erase(browser->GetIdentifier());
    passkeys_.erase(browser->GetIdentifier());
    located_.erase(browser->GetIdentifier());
  }

  void OnContextReleased(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefV8Context> context) override {
    if (Rules().context && Rules().context->IsSame(context)) Rules() = {};
    calls_->Release(context);
    places_->Release(context);
    playback_->Release(context);
  }

  void OnFocusedNodeChanged(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                            CefRefPtr<CefDOMNode> node) override {
    if (!browser || !frame) return;
    const bool secret = node && node->IsFormControlElement() &&
                        node->GetFormControlElementType() == DOM_FORM_CONTROL_TYPE_INPUT_PASSWORD;
    const auto place = frame->GetIdentifier().ToString();
    // A frame keeps its name when its document changes, so every new password field is reported.
    if (secret) secrets_.insert(place);
    if (secret || secrets_.erase(place) > 0) {
      auto message = CefProcessMessage::Create(plume::message::kSecret);
      message->GetArgumentList()->SetBool(0, secret);
      frame->SendProcessMessage(PID_BROWSER, message);
    }
    if (!frame->IsMain()) return;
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
    if (message->GetName() == kLocation) {
      places_->Answer(list);
      return true;
    }
    if (message->GetName() == plume::message::kSpot) {
      AnswerSpot(frame, list);
      return true;
    }
    if (message->GetName() == plume::message::kPull) {
      PullAnswer::Ask(frame, list);
      return true;
    }
    if (message->GetName() == plume::message::kTouched) {
      auto answer = CefProcessMessage::Create(plume::message::kTouched);
      answer->GetArgumentList()->SetInt(0, list->GetInt(0));
      if (frame) frame->SendProcessMessage(PID_BROWSER, answer);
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
      // Include blank and child frames. Only Plume's fixed scripts run source text in a page.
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
  // Tells the engine whether a point belongs to the page itself or a frame that shares its origin.
  //
  // A page can fake this, but it could just as well pass on what it received. An embedded website can't.
  static void AnswerSpot(CefRefPtr<CefFrame> frame, CefRefPtr<CefListValue> question) {
    if (!frame || !frame->IsMain()) return;
    const auto context = frame->GetV8Context();
    const bool entered = context && context->Enter();
    static constexpr char script[] = R"JS((x, y, direct, nested) => {
        // A closed shadow root shows only its host, so an embedded website inside it could pass for the page. Only these
        // elements can be such a host, and only a frame that can't be found makes one suspicious.
        const host = /^(article|aside|blockquote|body|div|footer|h[1-6]|header|main|nav|p|section|span|.*-.*)$/i;
        const frames = root => [...root.querySelectorAll('iframe,frame,object')].filter(item => item.contentWindow).length;
        const all = root => [...root.querySelectorAll('*')].reduce(
            (sum, item) => item.shadowRoot ? sum + all(item.shadowRoot) : sum, frames(root));
        const complete = place => (place.ownerDocument ?? place) !== document ? !nested
            : frames(document) >= direct || all(document) >= direct;
        let place = document, left = x * innerWidth, top = y * innerHeight;
        for (let depth = 0; depth < 16; ++depth) {
            const item = place.elementFromPoint(left, top);
            if (!item) return depth > 0;
            if (item.shadowRoot && item.shadowRoot !== place) { place = item.shadowRoot; continue; }
            if (!/^(iframe|frame|object|embed|fencedframe)$/i.test(item.tagName))
                return !host.test(item.tagName) || complete(place);
            const inner = item.contentDocument;
            if (!inner) return false;
            const box = item.getBoundingClientRect();
            // The point can't be followed into a scaled or turned frame.
            if (Math.abs(box.width - item.offsetWidth) > 1 || Math.abs(box.height - item.offsetHeight) > 1) return false;
            left -= box.left + item.clientLeft;
            top -= box.top + item.clientTop;
            place = inner;
        }
        return false;
    })JS";
    CefRefPtr<CefV8Value> check;
    CefRefPtr<CefV8Exception> error;
    bool safe = false;
    if (entered && context->Eval(script, "plume:spot", 1, check, error) && check && check->IsFunction()) {
      const auto answer = check->ExecuteFunction(nullptr, {CefV8Value::CreateDouble(question->GetDouble(1)),
                                                           CefV8Value::CreateDouble(question->GetDouble(2)),
                                                           CefV8Value::CreateInt(question->GetInt(3)),
                                                           CefV8Value::CreateInt(question->GetInt(4))});
      safe = answer && answer->IsBool() && answer->GetBoolValue();
    }
    if (entered) context->Exit();
    auto message = CefProcessMessage::Create(plume::message::kSpot);
    message->GetArgumentList()->SetInt(0, question->GetInt(0));
    message->GetArgumentList()->SetBool(1, safe);
    frame->SendProcessMessage(PID_BROWSER, message);
  }

  std::set<int> direct_;
  // Browsers whose focus is in a text field of the main document.
  std::set<int> fields_;
  std::set<std::string> secrets_;
  // Browsers whose websites may ask Plume for passkeys.
  std::set<int> passkeys_;
  // Browsers whose websites may ask Plume for the Mac's position.
  std::set<int> located_;
  CefRefPtr<PasskeyCalls> calls_ = new PasskeyCalls;
  CefRefPtr<LocationCalls> places_ = new LocationCalls;
  CefRefPtr<PlaybackRequests> playback_ = new PlaybackRequests;
  bool filling_ = false;
  IMPLEMENT_REFCOUNTING(HelperApp);
};

}  // namespace

int main(int argc, char* argv[]) {
  // Sandbox.c already ran, before the framework this program links could run any code.
  const std::string framework_path = plume::FrameworkBinary(plume::kHelperLevels);
  if (!PlumeSandboxEntered() || framework_path.empty()) {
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

  // The framework is in memory since launch. This finds its functions for the C++ wrapper.
  int code = 1;
  if (cef_load_library(framework_path.c_str())) {
    CefMainArgs main_args(static_cast<int>(arguments.size() - 1), arguments.data());
    CefRefPtr<HelperApp> app(new HelperApp);
    code = CefExecuteProcess(main_args, app.get(), nullptr);
    cef_unload_library();
  }
  return code;
}
