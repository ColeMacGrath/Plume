// One Chromium page drawn off screen for Plume, with Plume's rules applied to everything it asks for.

#ifndef PLUME_ENGINE_PAGE_CLIENT_H_
#define PLUME_ENGINE_PAGE_CLIENT_H_

#ifdef __cplusplus

#include <xpc/xpc.h>

#include <chrono>
#include <deque>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "FrameRing.h"
#include "PreviewProof.h"
#include "include/cef_client.h"
#include "include/cef_frame_handler.h"
// cef_helpers.h needs these two before it.
#include "include/base/cef_callback.h"
#include "include/wrapper/cef_closure_task.h"
#include "include/wrapper/cef_helpers.h"

namespace plume {

struct ProxyGuard;

class PageClient : public CefClient,
                   public CefRenderHandler,
                   public CefAccessibilityHandler,
                   public CefLoadHandler,
                   public CefDisplayHandler,
                   public CefLifeSpanHandler,
                   public CefRequestHandler,
                   public CefResourceRequestHandler,
                   public CefDownloadHandler,
                   public CefDialogHandler,
                   public CefFindHandler,
                   public CefPermissionHandler,
                   public CefJSDialogHandler,
                   public CefContextMenuHandler,
                   public CefFocusHandler,
                   public CefKeyboardHandler,
                   public CefFrameHandler {
 public:
  PageClient(std::string identifier,
             int width,
             int height,
             double scale,
             bool visible,
             std::shared_ptr<ProxyGuard> proxy_guard);

  /// Missing policy and one-use HTTP documents disable scripts for the entire browser.
  bool enable_scripts = false;
  bool allow_peers = false;
  // Whether websites may ask Plume for passkeys. Private pages have none.
  bool passkeys = false;
  // Whether websites may ask Plume for the Mac's position. Private pages can't.
  bool location = false;
  /// Reads the display's frame rate from a create or resize message.
  void ReadRate(xpc_object_t message);
  /// Set before Start and immutable across CEF threads. Only this exact assistant document may load.
  std::optional<std::string> assistant_url;
  /// Only an ordinary persistent page may return a temporary picture.
  bool allow_previews = false;

  /// Starts Chromium for this page. Returns false if CEF refuses.
  bool Start(const std::string& url, CefRefPtr<CefRequestContext> context);

  /// Handles a message addressed to this page.
  void Receive(const std::string& operation, xpc_object_t message);

  /// Closes the browser. The engine is told through PageClosed once Chromium lets go.
  void Close();

  /// Reports a finished or refused PDF.
  void Printed(int64_t id, bool ok);

  /// Whether Plume has already asked to close this page.
  bool IsClosing() const { return closing_; }

  /// The only extension this page may show, or empty for a website. Set before Start.
  std::string extension;
  /// Whether the page chooses its own size, as an extension's popup does.
  bool fits = false;

  /// Whether the person has just clicked or typed in this extension's own page.
  bool JustUsed(int browser, const std::string& extension) const;

  /// This page's browser if it is open in one saved profile.
  CefRefPtr<CefBrowser> BrowserIn(const std::string& space) const;

  // CefClient
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                CefProcessId source,
                                CefRefPtr<CefProcessMessage> message) override;
  CefRefPtr<CefRenderHandler> GetRenderHandler() override { return this; }
  CefRefPtr<CefAccessibilityHandler> GetAccessibilityHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefPermissionHandler> GetPermissionHandler() override { return this; }
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }
  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override { return this; }
  CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }
  CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
  CefRefPtr<CefFrameHandler> GetFrameHandler() override { return this; }

  CefRefPtr<CefDialogHandler> GetDialogHandler() override { return this; }
  CefRefPtr<CefFindHandler> GetFindHandler() override { return this; }
  void OnFindResult(CefRefPtr<CefBrowser>, int, int, const CefRect&, int, bool) override;
  void OnMediaAccessChange(CefRefPtr<CefBrowser>, bool, bool) override;
  bool OnFileDialog(CefRefPtr<CefBrowser>, FileDialogMode, const CefString&, const CefString&,
                    const std::vector<CefString>&, const std::vector<CefString>&,
                    const std::vector<CefString>&, CefRefPtr<CefFileDialogCallback>) override;

  // CefRenderHandler
  void GetViewRect(CefRefPtr<CefBrowser> browser, CefRect& rect) override;
  bool GetScreenInfo(CefRefPtr<CefBrowser> browser, CefScreenInfo& info) override;
  void OnPopupShow(CefRefPtr<CefBrowser> browser, bool show) override;
  void OnPopupSize(CefRefPtr<CefBrowser> browser, const CefRect& rect) override;
  void OnPaint(CefRefPtr<CefBrowser> browser,
               PaintElementType type,
               const RectList& dirty,
               const void* buffer,
               int width,
               int height) override {}
  void OnAcceleratedPaint(CefRefPtr<CefBrowser> browser,
                          PaintElementType type,
                          const RectList& dirty,
                          const CefAcceleratedPaintInfo& info) override;
  void OnScrollOffsetChanged(CefRefPtr<CefBrowser> browser, double x, double y) override;
  void OnImeCompositionRangeChanged(CefRefPtr<CefBrowser> browser,
                                    const CefRange& range,
                                    const RectList& bounds) override;

  // CefFrameHandler
  void OnFrameDestroyed(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame) override;

  // CefKeyboardHandler
  bool OnKeyEvent(CefRefPtr<CefBrowser> browser, const CefKeyEvent& event, CefEventHandle os_event) override;

  // CefAccessibilityHandler
  void OnAccessibilityTreeChange(CefRefPtr<CefValue> value) override;
  void OnAccessibilityLocationChange(CefRefPtr<CefValue> value) override;

  // CefLoadHandler
  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser, bool loading, bool back, bool forward) override;
  void OnLoadStart(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, TransitionType) override;
  void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int status) override;
  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode code,
                   const CefString& text,
                   const CefString& url) override;

  // CefDisplayHandler
  void OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& url) override;
  void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString& title) override;
  bool OnAutoResize(CefRefPtr<CefBrowser> browser, const CefSize& size) override;
  void OnLoadingProgressChange(CefRefPtr<CefBrowser> browser, double progress) override;
  bool StartDragging(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDragData> data, DragOperationsMask allowed, int x,
                     int y) override;
  void UpdateDragCursor(CefRefPtr<CefBrowser> browser, DragOperation operation) override;
  bool OnCursorChange(CefRefPtr<CefBrowser> browser,
                      CefCursorHandle cursor,
                      cef_cursor_type_t type,
                      const CefCursorInfo& custom) override;
  void OnFullscreenModeChange(CefRefPtr<CefBrowser> browser, bool fullscreen) override;
  bool OnConsoleMessage(CefRefPtr<CefBrowser> browser,
                        cef_log_severity_t level,
                        const CefString& message,
                        const CefString& source,
                        int line) override {
    return true;  // Page console output never reaches a log.
  }

  // CefLifeSpanHandler
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override;
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     int popup_id,
                     const CefString& target_url,
                     const CefString& target_frame_name,
                     WindowOpenDisposition disposition,
                     bool user_gesture,
                     const CefPopupFeatures& features,
                     CefWindowInfo& window_info,
                     CefRefPtr<CefClient>& client,
                     CefBrowserSettings& settings,
                     CefRefPtr<CefDictionaryValue>& extra_info,
                     bool* no_javascript_access) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;

  // CefRequestHandler
  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool user_gesture,
                      bool is_redirect) override;
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        const CefString& target_url,
                        WindowOpenDisposition disposition,
                        bool user_gesture) override;
  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(CefRefPtr<CefBrowser> browser,
                                                                 CefRefPtr<CefFrame> frame,
                                                                 CefRefPtr<CefRequest> request,
                                                                 bool is_navigation,
                                                                 bool is_download,
                                                                 const CefString& request_initiator,
                                                                 bool& disable_default_handling) override;
  bool GetAuthCredentials(CefRefPtr<CefBrowser> browser,
                          const CefString& origin_url,
                          bool is_proxy,
                          const CefString& host,
                          int port,
                          const CefString& realm,
                          const CefString& scheme,
                          CefRefPtr<CefAuthCallback> callback) override;
  bool OnSelectClientCertificate(CefRefPtr<CefBrowser> browser,
                                 bool is_proxy,
                                 const CefString& host,
                                 int port,
                                 const X509CertificateList& certificates,
                                 CefRefPtr<CefSelectClientCertificateCallback> callback) override;
  bool OnCertificateError(CefRefPtr<CefBrowser> browser,
                          cef_errorcode_t error,
                          const CefString& url,
                          CefRefPtr<CefSSLInfo> info,
                          CefRefPtr<CefCallback> callback) override {
    return false;  // Plume never continues past a certificate error.
  }
  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                 TerminationStatus status,
                                 int error_code,
                                 const CefString& error_string) override;

#if defined(PLUME_FIXTURES)
  CefRefPtr<CefResourceHandler> GetResourceHandler(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>,
                                                   CefRefPtr<CefRequest>) override;
#endif

  // CefResourceRequestHandler (IO thread)
  CefRefPtr<CefCookieAccessFilter> GetCookieAccessFilter(
      CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>) override;
  ReturnValue OnBeforeResourceLoad(CefRefPtr<CefBrowser> browser,
                                   CefRefPtr<CefFrame> frame,
                                   CefRefPtr<CefRequest> request,
                                   CefRefPtr<CefCallback> callback) override;
  void OnProtocolExecution(CefRefPtr<CefBrowser> browser,
                           CefRefPtr<CefFrame> frame,
                           CefRefPtr<CefRequest> request,
                           bool& allow_os_execution) override {
    allow_os_execution = false;  // Plume declines requests to open other apps.
  }

  // CefDownloadHandler
  bool CanDownload(CefRefPtr<CefBrowser> browser, const CefString& url, const CefString& method) override;
  bool OnBeforeDownload(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefDownloadItem> item,
                        const CefString& suggested_name,
                        CefRefPtr<CefBeforeDownloadCallback> callback) override;
  void OnDownloadUpdated(CefRefPtr<CefBrowser>, CefRefPtr<CefDownloadItem>,
                         CefRefPtr<CefDownloadItemCallback>) override;

  // CefPermissionHandler
  bool OnRequestMediaAccessPermission(CefRefPtr<CefBrowser> browser,
                                      CefRefPtr<CefFrame> frame,
                                      const CefString& origin,
                                      uint32_t requested,
                                      CefRefPtr<CefMediaAccessCallback> callback) override;
  bool OnShowPermissionPrompt(CefRefPtr<CefBrowser> browser,
                              uint64_t prompt_id,
                              const CefString& origin,
                              uint32_t requested,
                              CefRefPtr<CefPermissionPromptCallback> callback) override;

  // CefJSDialogHandler
  bool OnJSDialog(CefRefPtr<CefBrowser> browser,
                  const CefString& origin,
                  JSDialogType type,
                  const CefString& message,
                  const CefString& prompt,
                  CefRefPtr<CefJSDialogCallback> callback,
                  bool& suppress) override;
  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString& message,
                            bool is_reload,
                            CefRefPtr<CefJSDialogCallback> callback) override;
  void OnResetDialogState(CefRefPtr<CefBrowser> browser) override;

  // CefContextMenuHandler
  void OnBeforeContextMenu(CefRefPtr<CefBrowser> browser,
                           CefRefPtr<CefFrame> frame,
                           CefRefPtr<CefContextMenuParams> params,
                           CefRefPtr<CefMenuModel> model) override;

  /// Sends the picture under the newest menu to Plume once Chromium has decoded it.
  void CopyImage();
  void CopiedImage(int64_t id, CefRefPtr<CefImage> image);
  void SendPicture(int64_t id, xpc_object_t png);

  // CefFocusHandler
  void OnTakeFocus(CefRefPtr<CefBrowser> browser, bool next) override {}

 private:
  xpc_object_t Message(const char* operation) const;
  void SendSecurity();
  std::optional<std::string> PreviewAddress() const;
  void ClearSite(xpc_object_t message);
  void RequestPreview(xpc_object_t message);
  void ReplyPreview(int64_t id, int64_t revision, const PreviewProof::Picture& picture);
  void InvalidatePreview();
  int64_t preview_revision_ = 1;
  bool preview_committed_ = false;
  bool preview_capture_active_ = false;
  CefRefPtr<PreviewProof> preview_;
  void Navigate(xpc_object_t message);
  void Mouse(xpc_object_t message);
  void Key(xpc_object_t message);
  void Ime(xpc_object_t message);
  void Edit(xpc_object_t message);
  /// Writes the whole document as a PDF into one private folder.
  void Print(xpc_object_t message);
  /// Asks the main document whether it stands at its top, for two fingers that pull it down.
  void Pull(xpc_object_t message);
  /// Passes a login request to the renderer of the main HTTPS document.
  void Login(xpc_object_t message);
  /// Checks a login message from the renderer and passes it to Plume.
  void LoginReport(CefRefPtr<CefListValue> list);
  /// Passes one passkey call to Plume with the address of the document that made it.
  void PasskeyCall(CefRefPtr<CefFrame> frame, CefRefPtr<CefListValue> list);
  /// Returns Plume's answer to the document that is waiting for it.
  void PasskeyAnswer(xpc_object_t message);
  /// Tells Plume that a document starts or stops needing the position, with the address of that document.
  void LocationCall(CefRefPtr<CefFrame> frame, CefRefPtr<CefListValue> list);
  /// Passes one checked answer to the document it is for, if that site is still open.
  void LocationAnswer(xpc_object_t message);
  void Resize(xpc_object_t message);
  void Blocked(const std::string& url, const char* reason);

  void CancelQuestions();
  /// Tells Plume whether the page takes the dragged item where it is now.
  void SendDragAllowed(bool allowed);
  /// Moves something dragged from this page.
  void MoveDrag(const CefMouseEvent& event);
  /// Releases the dragged item, then finishes once the page has answered or after a short limit.
  void DropDrag(const CefMouseEvent& event);
  /// Ends the drag now, delivering the item only when the page accepts it at `event`.
  void EndDrag(const CefMouseEvent& event, bool drop, DragOperation outside = DRAG_OPERATION_NONE);
  /// Adds what another app may receive: a web address, text and the picture's own file.
  void Export(CefRefPtr<CefDragData> data, xpc_object_t message) const;
  /// Hands a checked drop to the page at the place where the person let go.
  void Deliver();
  /// Takes another app's item away from the page without dropping it.
  void LeaveDrop();
  /// Shows files from another app over the page, then delivers Plume's private copies on a drop.
  void DragFiles(xpc_object_t message);
  /// Resolves at most `limit` private upload copies made by Plume for this page.
  std::optional<std::vector<CefString>> StagedFiles(xpc_object_t list, size_t limit) const;
  /// Ends an unanswered sign-in when its navigation, page or person has gone.
  void CancelSignIn();
  /// Asks Plume for a name and password when the page being opened itself requires them.
  void AskSignIn(const std::string& origin, const std::string& host, int port, CefRefPtr<CefAuthCallback> callback);
  /// Whether the visible page and all its frames share one verified origin, or are blank.
  bool OneSite() const;
  /// Whether `frame` belongs to the page itself rather than to a website embedded in it.
  bool IsOwn(CefRefPtr<CefFrame> frame) const;
  /// Asks the main document whether a point belongs to it, and returns the question's number.
  int AskSpot(const CefMouseEvent& event);
  /// Notes who receives a click, before the click is sent.
  void NotePress(const CefMouseEvent& event);
  /// Notes who receives text or a key press, before it is sent.
  void NoteTyping();
  /// Refuses files until every embedded website has handled the input and its permission to ask has run out.
  void NoteEmbeddedInput();
  /// Whether no embedded website can be the one asking for files.
  bool EmbeddedSitesAreQuiet();
  /// Opens the waiting file question, or refuses it if an embedded website could be asking.
  void DecidePicker();
  /// Sends the file question to Plume.
  void AskForFiles();
  void Answer(xpc_object_t message);
  int64_t question_ = 0;
  uint32_t requested_ = 0;
  bool multiple_ = false;
  bool media_granted_ = false;
  /// Until when an approved device may still be starting. See OnMediaAccessChange.
  std::chrono::steady_clock::time_point capture_due_;
  uint32_t capture_awaited_ = 0;
  /// Counts capture reports and documents, so a held end never reaches a later one.
  uint64_t capture_change_ = 0;
  void EndCapture(CefRefPtr<CefBrowser> browser, uint64_t change);
  void ReportCapture(CefRefPtr<CefBrowser> browser, bool video, bool audio);
  void EndMicrophone();
  std::string requested_origin_;
  std::string approved_microphone_;
  bool microphone_active_ = false;
  CefRefPtr<CefFileDialogCallback> picker_;
  // Whether picker_ still waits to learn who was clicked.
  bool picker_waiting_ = false;
  // Clicks whose owner isn't known yet, by question number.
  std::set<int> presses_;
  // Embedded websites that may still have input to handle, by frame, with the newest question.
  std::map<std::string, int> touched_;
  std::chrono::steady_clock::time_point embedded_input_at_{};
  std::chrono::steady_clock::time_point popup_at_{};
  int spot_id_ = 0;
  CefRefPtr<CefMediaAccessCallback> media_;
  // Some call sites request independent devices concurrently. Hold at most one distinct request.
  struct WaitingDevice {
    CefRefPtr<CefFrame> frame;
    CefString origin;
    uint32_t mask;
    CefRefPtr<CefMediaAccessCallback> callback;
  };
  std::optional<WaitingDevice> waiting_device_;
  // A single native gesture leading from the current document to a download.
  struct DownloadIntent {
    std::string original;
    std::string target;
    std::string document;
    bool generated = false;
    std::chrono::steady_clock::time_point expires = std::chrono::steady_clock::now() + std::chrono::minutes(2);
    bool Current() const { return std::chrono::steady_clock::now() <= expires; }
  };
  std::optional<DownloadIntent> download_navigation_;
  std::optional<DownloadIntent> download_approval_;
  void CancelDownloadHandoffs();
  void FlushDownloadHandoffs();
  bool load_in_progress_ = false;
  void DownloadRequest(const std::string& operation, xpc_object_t message);
  void RejectRetry(uint32_t id);
  bool GrantRetry(uint32_t id, std::string source);
  struct Download {
    CefRefPtr<CefBeforeDownloadCallback> start;
    CefRefPtr<CefDownloadItemCallback> control;
    std::string path;
    std::string source;
    std::string document;
    std::string target;
    xpc_object_t handoff = nullptr;
    bool retryable = false;
    bool generated = false;
    bool cancelled = false;
    bool stopped_by_user = false;
  };
  std::map<uint32_t, Download> downloads_;
  // A bounded, page-local grant for a new HTTPS GET. Never accept a retry URL from IPC.
  std::map<uint32_t, std::string> download_retries_;
  struct PendingRetry {
    uint32_t id;
    std::string source;
    bool abandoned = false;
  };
  std::optional<PendingRetry> pending_retry_;
  const std::string identifier_;
  CefRefPtr<CefBrowser> browser_;
  int width_;
  int height_;
  double scale_;
  bool visible_;
  // The tab is selected but nobody can see its window. Drawing stops and everything else continues.
  bool covered_ = false;
  // An assistive app is reading the page.
  bool outline_ = false;
  bool started_ = false;
  // Held on the browser UI thread until the signed app answers or the page closes.
  int64_t lookup_id_ = 0;
  CefRefPtr<CefCallback> lookup_;
  bool closing_ = false;
  std::shared_ptr<ProxyGuard> proxy_guard_;
  std::string last_proxy_auth_key_;  // IO thread only: prevents infinite 407 loops on wrong credentials.
  std::string http_origin_;  // The one origin Plume allowed over HTTP for the current visit.
  FrameRing view_;
  FrameRing popup_;
  CefRect popup_rect_;
  CefRefPtr<CefJSDialogCallback> dialog_;
  // The picture the person right-clicked and its document. Only a menu sets it, and it allows one copy.
  struct MenuPicture {
    std::string url;
    std::string document;
  };
  std::optional<MenuPicture> menu_picture_;
  // The document a running copy belongs to. A newer copy or a hidden page ends the older one.
  std::string copying_;
  int64_t copy_id_ = 0;
  // Something dragged from this page. It enters the page with the next pointer move. Plume hands it to other apps.
  CefRefPtr<CefDragData> dragged_;
  DragOperationsMask drag_allowed_ = DRAG_OPERATION_NONE;
  DragOperation drag_operation_ = DRAG_OPERATION_NONE;
  bool drag_inside_ = false;
  // Drag positions the page has not answered yet. A drop waits for them, because the last answer decides it.
  int drag_waiting_ = 0;
  std::optional<CefMouseEvent> drop_at_;
  // The latest pointer position and whether the left button is down, for a drag that starts after a quick flick.
  CefMouseEvent pointer_;
  bool held_ = false;
  int rate_ = 60;
  // A website may ask to print once by itself. After that it needs a recent click or key press.
  bool asked_to_print_ = false;
  bool print_waiting_ = false;
  // This document already reported that Chromium refused protected playback.
  bool playback_refused_ = false;
  /// Remembers and tells Plume whether a password field of this frame has the focus.
  void SecretFocus(const std::string& frame, bool focused);
  /// The frame whose password field has the focus.
  std::string secret_frame_;
  std::chrono::steady_clock::time_point pressed_at_{};
  // Shortcuts the page sees first: Plume's number and the key. Used ones never come back, so keep only a few.
  std::deque<std::pair<int64_t, int>> shortcuts_;
  // Files from another app are over the page. Their names stay out of the engine until the drop.
  bool files_inside_ = false;
  DragOperationsMask inside_allowed_ = DRAG_OPERATION_NONE;
  // What Chromium holds over the page: stand-ins until the drop.
  CefRefPtr<CefDragData> inside_;
  // A drop that waits until the main document says it isn't over an embedded website.
  struct Drop {
    CefMouseEvent event;
    std::string document;
    int question = 0;
    std::vector<CefString> files;
    std::optional<std::string> link, title, text;
  };
  std::optional<Drop> drop_;
  // The HTTPS main navigation still waiting for its response, and its unanswered sign-in.
  std::string opening_;
  int sign_in_attempts_ = 0;
  CefRefPtr<CefAuthCallback> sign_in_;
  // Servers waiting for a certificate or for none. Chromium continues without one when a callback goes away.
  struct CertificateRequest {
    X509CertificateList certificates;
    CefRefPtr<CefSelectClientCertificateCallback> callback;
  };
  std::map<int64_t, CertificateRequest> certificates_;
  int64_t certificate_count_ = 0;
  // Messages that arrived before Chromium finished creating the browser, replayed in order.
  std::vector<std::pair<std::string, xpc_object_t>> pending_;

  // Work on another thread can hold the last reference, and a page must end on the main one.
  IMPLEMENT_REFCOUNTING_DELETE_ON_UIT(PageClient);
};

}  // namespace plume

#endif  // __cplusplus

#endif  // PLUME_ENGINE_PAGE_CLIENT_H_
