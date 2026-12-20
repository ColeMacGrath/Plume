// Local DevTools request for an isolated, temporary picture. No debugger port or page-supplied code.
#ifndef PLUME_ENGINE_PREVIEW_PROOF_H_
#define PLUME_ENGINE_PREVIEW_PROOF_H_

#ifdef __cplusplus

#include <functional>
#include <string>
#include <vector>

#include "include/cef_browser.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_registration.h"
#include "include/cef_values.h"

namespace plume {

class PreviewProof final : public CefDevToolsMessageObserver {
 public:
  using Picture = std::vector<uint8_t>;
  using Completion = std::function<void(Picture)>;

  PreviewProof(CefRefPtr<CefBrowser> browser, double scale, Completion complete);
  void Start();
  void Cancel();

  void OnDevToolsMethodResult(CefRefPtr<CefBrowser> browser, int id, bool success,
                             const void* result, size_t size) override;
  void OnDevToolsEvent(CefRefPtr<CefBrowser> browser, const CefString& method,
                      const void* params, size_t size) override;
  void OnDevToolsAgentDetached(CefRefPtr<CefBrowser> browser) override;

 private:
  enum class Step { kRuntime, kFrame, kBefore, kMetrics, kScreenshot, kAfter };
  void Send(Step step, const char* method, CefRefPtr<CefDictionaryValue> params = nullptr);
  void Evaluate(Step step);
  void Finish(Picture picture = {});

  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefRegistration> registration_;
  Completion complete_;
  const double scale_;
  int message_id_ = 0;
  Step step_ = Step::kRuntime;
  struct Context {
    std::string frame;
    std::string unique;
  };
  std::vector<Context> contexts_;
  std::string selected_;
  Picture picture_;
  IMPLEMENT_REFCOUNTING(PreviewProof);
};

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_ENGINE_PREVIEW_PROOF_H_
