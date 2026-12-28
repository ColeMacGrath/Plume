// The messages between Plume and its Chromium engine, and the limits every value must respect.
//
// Plume.app is the only client. Both sides check the other's signature (same team, exact identifier),
// but the engine still treats every value as untrusted input, and Plume treats everything the engine
// reports as the page's word. Keep this file in step with ChromiumMessage.swift.

#ifndef PLUME_ENGINE_MESSAGES_H_
#define PLUME_ENGINE_MESSAGES_H_

#ifdef __cplusplus

#include <cstddef>

namespace plume::message {

// Every message is an XPC dictionary with an operation and, for page messages, a page identifier.
inline constexpr char kOperation[] = "op";
inline constexpr char kPage[] = "page";

// Plume → engine.
inline constexpr char kHello[] = "hello";          // extensions (JSON). reply: version, values
inline constexpr char kCreate[] = "create";        // space, private, url, size, scale, visible, scriptsEnabled, allowPeers, passkeys, location, blockThirdParty
inline constexpr char kClose[] = "close";
inline constexpr char kNavigate[] = "navigate";    // url, http (one exact origin allowed over HTTP)
inline constexpr char kBack[] = "back";
inline constexpr char kForward[] = "forward";
inline constexpr char kReload[] = "reload";
inline constexpr char kStop[] = "stop";
inline constexpr char kResize[] = "resize";        // width, height, scale, rate
inline constexpr char kVisible[] = "visible";      // value
inline constexpr char kCovered[] = "covered";      // value
inline constexpr char kFocus[] = "focus";          // value
inline constexpr char kMouse[] = "mouse";          // kind, x, y, button, clicks, modifiers, dx, dy
inline constexpr char kKey[] = "key";              // kind, code, character, unmodified, modifiers, id (shortcuts)
inline constexpr char kIme[] = "ime";              // kind, text, from, to, selectionFrom, selectionTo
inline constexpr char kEdit[] = "edit";            // command, word (respell, learn)
inline constexpr char kZoom[] = "zoom";            // level
inline constexpr char kScripts[] = "scripts";      // site, value
inline constexpr char kProxy[] = "proxy";          // space, private, mode, pacUrl, pacMandatory, webrtcPolicy, dohMode, builtInDns, blockMode, credentials,
                                                  // paths (verdict, host and path on three lines), optional request
inline constexpr char kDialogReply[] = "dialogReply";  // accept, text
// Plume asks for a PDF: id, url, width, height, directory. The engine answers with id and value, or passes on a
// website's own request to print, without either.
inline constexpr char kPrint[] = "print";
inline constexpr char kFind[] = "find";            // text, forward, next
inline constexpr char kRemoveSpace[] = "removeSpace";  // space, optional request
inline constexpr char kClearSite[] = "clearSite";  // request, url of the page that is open. Its origin loses its storage and cookies
inline constexpr char kErased[] = "erased";  // request, ok
// A path-only CEF operation receives a descriptor for a scoped app-owned staging object.
inline constexpr char kDirectory[] = "directory";  // destination: directory FD, id, single name
inline constexpr char kFiles[] = "files";          // answer: array of read-only snapshot FDs, id
inline constexpr char kQuit[] = "quit";
// Store extensions. Both changes apply when the engine starts again, and reply with erased.
inline constexpr char kInstallExtension[] = "installExtension";  // request, extension, directory
inline constexpr char kRemoveExtension[] = "removeExtension";    // request, extension
inline constexpr char kChooseExtension[] = "chooseExtension";    // request, extension, choice (JSON), for open profiles
inline constexpr char kExtensionReply[] = "extensionReply";      // id, body (JSON)
inline constexpr char kExtensionEvent[] = "extensionEvent";      // space, extension, body (JSON)

inline constexpr char kSecureDns[] = "secureDNS";  // value, optional request answered with whether lookups follow it
inline constexpr char kSecurityList[] = "securityList";          // request, list, the certificates to refuse
inline constexpr size_t kMaxSecurityListBytes = 4 << 20;

// Engine → Plume.
inline constexpr char kFrame[] = "frame";          // slot, surface (first use of a slot), width, height, scale
inline constexpr char kPopup[] = "popup";          // show, x, y, width, height, slot, surface
// The website enters or leaves full screen. Plume sends it back without a value to end one.
inline constexpr char kFullScreen[] = "fullScreen";  // value
inline constexpr char kState[] = "state";          // url, secure, secureCall, title, loading, back, forward, progress
inline constexpr char kSecurity[] = "security";    // url, secure
inline constexpr char kFailure[] = "failure";      // code, url, status (an HTTP answer without content)
inline constexpr char kBlocked[] = "blocked";      // url, reason
inline constexpr char kCursor[] = "cursor";        // type
inline constexpr char kUnusedKey[] = "unusedKey";  // id of a key message the page did nothing with
inline constexpr char kOpenTab[] = "openTab";      // url, background
// Something is dragged over the page. Plume sends enter, over, exit and drop for files from other apps.
// The engine sends start, allowed and end, for its own drags as well.
inline constexpr char kDrag[] = "drag";            // kind, x, y, count, files; reply: kind, value, image
// A password-protected site needs a name and password. Plume answers with the same name.
inline constexpr char kSignIn[] = "signIn";        // site, retry; reply: accept, user, password
// A server asks for a certificate. The engine sends id, site, main and values, a JSON list of names and digests. Plume
// answers with id and the position of one, or without a position to continue with none.
inline constexpr char kCertificate[] = "certificate";
// A login field in the main document. Plume sends find, collect, asks and fill. The engine sends found, gone, typed
// and answer. A password travels only after the person submits it or picks it, and is never kept or logged.
inline constexpr char kLogin[] = "login";  // kind, id, name, password, origin; reply: kind, x, y, width, height, named, secret, value
// Whether the main document stands at its top at x and y, asked once while two fingers pull it down. Plume sends id, x and
// y. The engine answers with id and value.
inline constexpr char kPull[] = "pull";
// A passkey call from the main document. The engine sends id, text, url and clicked. Plume answers with id and text.
inline constexpr char kPasskey[] = "passkey";
// A main document that starts or stops needing the Mac's position. The engine sends id, url, value and precise. Plume
// answers with id, site and kind (allowed, position, unavailable or denied), and the numbers of a position.
inline constexpr char kLocation[] = "location";
// Asks the main document whether a point belongs to it or to an embedded website, and its answer. Only between the
// engine and its renderer, like kTouched.
inline constexpr char kSpot[] = "spot";
// Asks an embedded website to answer once it has handled every earlier click and key press.
inline constexpr char kTouched[] = "touched";
// What an assistive app can read. Plume turns it on with value. The engine sends change as JSON data for PageReader,
// or x and y when the page scrolled.
inline constexpr char kOutline[] = "outline";
// Chromium refused a page's request for protected playback. It carries nothing about the page or the request.
inline constexpr char kSecret[] = "secret";            // value: whether a password field has the page's focus
inline constexpr char kPlayback[] = "playback";
inline constexpr char kDialog[] = "dialog";        // kind, message, text, site
inline constexpr char kMenu[] = "menu";            // x, y, link, selection, editable, flags, misspelled, guesses (one per line), copies
// Copies the picture under the newest menu. Plume sends it without an address. The engine answers with picture, a PNG
// it encoded itself, or without one when that failed.
inline constexpr char kCopyImage[] = "copyImage";
inline constexpr char kFindResult[] = "findResult";  // found
inline constexpr char kComposition[] = "composition";  // x, y, width, height
inline constexpr char kCrashed[] = "crashed";
inline constexpr char kClosed[] = "closed";
inline constexpr char kTab[] = "tab";              // id, Chromium's number for a page in a saved profile
inline constexpr char kFit[] = "fit";              // width, height, for an extension's popup
inline constexpr char kExtensionCall[] = "extensionCall";  // id, space, extension, method, values (JSON)

// Limits shared with Plume. Anything larger is refused, never truncated silently.
inline constexpr size_t kMaxAddressBytes = 8192;
inline constexpr size_t kMaxTitleBytes = 1024;
inline constexpr size_t kMaxTextBytes = 16384;
// The longest login name, password or origin, matching LoginFile.
inline constexpr size_t kMaxLoginBytes = 1024;
// The longest passkey request or answer, matching PasskeyRequest.
inline constexpr size_t kMaxPasskeyBytes = 65536;
// One part of a page's description for assistive apps, matching OutlineChange.
inline constexpr size_t kMaxOutlineBytes = 4 << 20;
inline constexpr size_t kMaxIdentifierBytes = 64;
inline constexpr size_t kMaxPacBytes = 262144;
inline constexpr size_t kMaxCredentialBytes = 256;
inline constexpr size_t kMaxCredentials = 64;
inline constexpr size_t kMaxPathRules = 4096;
inline constexpr size_t kMaxPathRuleBytes = 1024;
inline constexpr size_t kMaxDragBytes = 524288;  // The picture that follows a dragged item.
inline constexpr size_t kMaxPictureBytes = 128 << 20;  // A copied picture as PNG.
inline constexpr int kMaxPictureSide = 8192;  // Chromium makes larger ones smaller.
inline constexpr int kMaxCursorPixels = 256;  // Each side, for a website's own pointer.
inline constexpr int kMaxViewPoints = 16384;
inline constexpr double kMaxScale = 4.0;
inline constexpr int kMaxRate = 120;  // Frames each second.
inline constexpr size_t kMaxPages = 256;
inline constexpr size_t kMaxApprovalBytes = 8 << 20;          // Every verified extension with its choice.
inline constexpr size_t kMaxExtensionBytes = 1 << 20;        // One request or event.
inline constexpr size_t kMaxExtensionReplyBytes = 32 << 20;  // Large enough for a picture of a page.
inline constexpr size_t kMaxExtensionCalls = 256;

}  // namespace plume::message

#endif  // __cplusplus

#endif  // PLUME_ENGINE_MESSAGES_H_
