#include "webview.h"

#include <wrl.h>

#include <algorithm>
#include <format>
#include <memory>
#include <iostream>

#include "util/composition.desktop.interop.h"
#include "util/string_converter.h"
#include "webview_host.h"

using namespace Microsoft::WRL;

namespace {

inline void ConvertColor(COREWEBVIEW2_COLOR& webview_color, int32_t color) {
  webview_color.B = color & 0xFF;
  webview_color.G = (color >> 8) & 0xFF;
  webview_color.R = (color >> 16) & 0xFF;
  webview_color.A = (color >> 24) & 0xFF;
}

inline WebviewPermissionKind CW2PermissionKindToPermissionKind(
    COREWEBVIEW2_PERMISSION_KIND kind) {
  using k = COREWEBVIEW2_PERMISSION_KIND;
  switch (kind) {
    case k::COREWEBVIEW2_PERMISSION_KIND_MICROPHONE:
      return WebviewPermissionKind::Microphone;
    case k::COREWEBVIEW2_PERMISSION_KIND_CAMERA:
      return WebviewPermissionKind::Camera;
    case k::COREWEBVIEW2_PERMISSION_KIND_GEOLOCATION:
      return WebviewPermissionKind::GeoLocation;
    case k::COREWEBVIEW2_PERMISSION_KIND_NOTIFICATIONS:
      return WebviewPermissionKind::Notifications;
    case k::COREWEBVIEW2_PERMISSION_KIND_OTHER_SENSORS:
      return WebviewPermissionKind::OtherSensors;
    case k::COREWEBVIEW2_PERMISSION_KIND_CLIPBOARD_READ:
      return WebviewPermissionKind::ClipboardRead;
    default:
      return WebviewPermissionKind::Unknown;
  }
}

inline COREWEBVIEW2_PERMISSION_STATE WebViewPermissionStateToCW2PermissionState(
    WebviewPermissionState state) {
  using s = COREWEBVIEW2_PERMISSION_STATE;
  switch (state) {
    case WebviewPermissionState::Allow:
      return s::COREWEBVIEW2_PERMISSION_STATE_ALLOW;
    case WebviewPermissionState::Deny:
      return s::COREWEBVIEW2_PERMISSION_STATE_DENY;
    default:
      return s::COREWEBVIEW2_PERMISSION_STATE_DEFAULT;
  }
}

}  // namespace

Webview::Webview(
    wil::com_ptr<ICoreWebView2CompositionController> composition_controller,
    WebviewHost* host, HWND hwnd, bool owns_window, bool offscreen_only)
    : composition_controller_(std::move(composition_controller)),
      host_(host),
      hwnd_(hwnd),
      owns_window_(owns_window) {
  webview_controller_ =
      composition_controller_.try_query<ICoreWebView2Controller3>();

  if (!webview_controller_ ||
      FAILED(webview_controller_->get_CoreWebView2(webview_.put()))) {
    return;
  }

  webview_controller_->put_BoundsMode(COREWEBVIEW2_BOUNDS_MODE_USE_RAW_PIXELS);
  webview_controller_->put_ShouldDetectMonitorScaleChanges(FALSE);
  webview_controller_->put_RasterizationScale(1.0);

  Setup();

  is_valid_ = CreateSurface(host->compositor(), hwnd, offscreen_only);
}

Webview::Webview(wil::com_ptr<ICoreWebView2Controller> controller,
                 WebviewHost* host, HWND hwnd, float scale)
    : host_(host), hwnd_(hwnd), owns_window_(true), scale_factor_(scale) {
  webview_controller_ = controller.try_query<ICoreWebView2Controller3>();

  if (!webview_controller_ ||
      FAILED(webview_controller_->get_CoreWebView2(webview_.put()))) {
    return;
  }

  webview_controller_->put_BoundsMode(COREWEBVIEW2_BOUNDS_MODE_USE_RAW_PIXELS);
  webview_controller_->put_ShouldDetectMonitorScaleChanges(FALSE);
  webview_controller_->put_RasterizationScale(scale);
  RECT bounds;
  GetClientRect(hwnd_, &bounds);
  webview_controller_->put_Bounds(bounds);

  wil::com_ptr<ICoreWebView2Settings> settings;
  if (SUCCEEDED(webview_->get_Settings(settings.put()))) {
    settings->put_AreDevToolsEnabled(FALSE);
  }

  Setup();
  SetWindowLongPtr(hwnd_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  is_valid_ = true;
}

void Webview::Setup() {
  wil::com_ptr<ICoreWebView2Settings> settings;
  if (SUCCEEDED(webview_->get_Settings(settings.put()))) {
    settings2_ = settings.try_query<ICoreWebView2Settings2>();

    settings->put_IsStatusBarEnabled(FALSE);
    settings->put_AreDefaultContextMenusEnabled(FALSE);
  }

  EnableSecurityUpdates();
  RegisterEventHandlers();
}

HWND Webview::CreatePageWindow(double width, double height,
                               const std::wstring& title, float* scale) {
  static const wchar_t* kClass = L"VnPathfinderPage";
  static const bool registered = [] {
    WNDCLASS wc = {};
    wc.lpszClassName = kClass;
    wc.lpfnWndProc = &Webview::PageWindowProc;
    wc.hInstance = GetModuleHandle(nullptr);
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH));
    return RegisterClass(&wc) != 0;
  }();
  if (!registered || width <= 0 || height <= 0) {
    return nullptr;
  }
  MONITORINFO monitor = {sizeof(MONITORINFO)};
  if (!GetMonitorInfo(MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY),
                      &monitor)) {
    return nullptr;
  }
  const RECT& work = monitor.rcWork;
  const double room_w = work.right - work.left;
  const double room_h = work.bottom - work.top;
  // More than this is sharper than a phone shows, and slower to stream.
  constexpr double kMaxScale = 2.5;
  const double fit =
      (std::min)({room_w / width, room_h / height, kMaxScale});
  // Even, as video sizes have to be.
  const int w = static_cast<int>(width * fit) & ~1;
  const int h = static_cast<int>(height * fit) & ~1;
  *scale = static_cast<float>(fit);
  return CreateWindowEx(
      WS_EX_APPWINDOW, kClass, title.c_str(), WS_POPUP | WS_CLIPCHILDREN,
      work.left + static_cast<int>((room_w - w) / 2),
      work.top + static_cast<int>((room_h - h) / 2), w, h, nullptr, nullptr,
      GetModuleHandle(nullptr), nullptr);
}

LRESULT CALLBACK Webview::PageWindowProc(HWND hwnd, UINT message,
                                         WPARAM wparam, LPARAM lparam) {
  auto* self =
      reinterpret_cast<Webview*>(GetWindowLongPtr(hwnd, GWLP_USERDATA));
  if (self) {
    switch (message) {
      case WM_CLOSE:
        if (self->window_closed_callback_) {
          self->window_closed_callback_();
        }
        return 0;
      case WM_SIZE: {
        RECT bounds;
        GetClientRect(hwnd, &bounds);
        if (bounds.right > 0 && bounds.bottom > 0) {
          self->webview_controller_->put_Bounds(bounds);
        }
        return 0;
      }
      case WM_MOVE:
        self->webview_controller_->NotifyParentWindowPositionChanged();
        return 0;
      case WM_SETFOCUS:
        self->webview_controller_->MoveFocus(
            COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
        return 0;
    }
  }
  return DefWindowProc(hwnd, message, wparam, lparam);
}

void Webview::SetWindowVisible(bool visible) {
  if (!IsValid() || !IsWindowed()) {
    return;
  }
  webview_controller_->put_IsVisible(visible);
  // Without taking the keyboard from whoever is at the PC: input from the
  // phone brings it to the front by itself.
  ShowWindow(hwnd_, visible ? SW_SHOWNOACTIVATE : SW_HIDE);
}

Webview::~Webview() {
  *alive_ = false;
  SweepSinks(true);
  if (IsWindowed() && webview_controller_) {
    SetWindowLongPtr(hwnd_, GWLP_USERDATA, 0);
    webview_controller_->Close();
  }
  if (owns_window_) {
    DestroyWindow(hwnd_);
  }
}

bool Webview::CreateSurface(
    winrt::com_ptr<ABI::Windows::UI::Composition::ICompositor> compositor,
    HWND hwnd, bool offscreen_only) {
  winrt::com_ptr<ABI::Windows::UI::Composition::IContainerVisual> root;
  if (FAILED(compositor->CreateContainerVisual(root.put()))) {
    return false;
  }

  surface_ = root.try_as<ABI::Windows::UI::Composition::IVisual>();
  assert(surface_);

  // initial size. doesn't matter as we resize the surface anyway.
  surface_->put_Size({1280, 720});
  surface_->put_IsVisible(true);

  // Create on-screen window for debugging purposes
  if (!offscreen_only) {
    window_target_ = util::TryCreateDesktopWindowTarget(compositor, hwnd);
    auto composition_target =
        window_target_
            .try_as<ABI::Windows::UI::Composition::ICompositionTarget>();
    if (composition_target) {
      composition_target->put_Root(surface_.get());
    }
  }

  winrt::com_ptr<ABI::Windows::UI::Composition::IVisual> webview_visual;
  compositor->CreateContainerVisual(
      reinterpret_cast<ABI::Windows::UI::Composition::IContainerVisual**>(
          webview_visual.put()));

  auto webview_visual2 =
      webview_visual.try_as<ABI::Windows::UI::Composition::IVisual2>();
  if (webview_visual2) {
    webview_visual2->put_RelativeSizeAdjustment({1.0f, 1.0f});
  }

  winrt::com_ptr<ABI::Windows::UI::Composition::IVisualCollection> children;
  root->get_Children(children.put());
  children->InsertAtTop(webview_visual.get());
  composition_controller_->put_RootVisualTarget(webview_visual2.get());

  webview_controller_->put_IsVisible(true);

  return true;
}

void Webview::EnableSecurityUpdates() {
  if (SUCCEEDED(webview_->CallDevToolsProtocolMethod(L"Security.enable", L"{}",
                                                     nullptr)) &&
      SUCCEEDED(webview_->GetDevToolsProtocolEventReceiver(
          L"Security.securityStateChanged",
          &devtools_protocol_event_receiver_))) {
    devtools_protocol_event_receiver_->add_DevToolsProtocolEventReceived(
        Callback<ICoreWebView2DevToolsProtocolEventReceivedEventHandler>(
            [this](ICoreWebView2* sender,
                   ICoreWebView2DevToolsProtocolEventReceivedEventArgs* args)
                -> HRESULT {
              if (devtools_protocol_event_callback_) {
                wil::unique_cotaskmem_string json_args;
                if (args->get_ParameterObjectAsJson(&json_args) == S_OK) {
                  std::string json = util::Utf8FromUtf16(json_args.get());
                  devtools_protocol_event_callback_(json.c_str());
                }
              }

              return S_OK;
            })
            .Get(),
        &event_registrations_.devtools_protocol_event_token_);
  }
}

void Webview::EmitDownloadEvent(int id, WebviewDownloadState state,
                                ICoreWebView2DownloadOperation* operation) {
  if (!download_event_callback_) {
    return;
  }
  WebviewDownloadEvent event{id, state, 0, -1, "", "", "", 0};
  operation->get_BytesReceived(&event.received);
  operation->get_TotalBytesToReceive(&event.total);
  COREWEBVIEW2_DOWNLOAD_INTERRUPT_REASON reason;
  if (SUCCEEDED(operation->get_InterruptReason(&reason))) {
    event.reason = static_cast<int>(reason);
  }
  wil::unique_cotaskmem_string value;
  if (SUCCEEDED(operation->get_Uri(&value))) {
    event.url = util::Utf8FromUtf16(value.get());
  }
  wil::unique_cotaskmem_string path;
  if (SUCCEEDED(operation->get_ResultFilePath(&path))) {
    event.path = util::Utf8FromUtf16(path.get());
  }
  wil::unique_cotaskmem_string mime;
  if (SUCCEEDED(operation->get_MimeType(&mime))) {
    event.mime = util::Utf8FromUtf16(mime.get());
  }
  download_event_callback_(event);
}

namespace {

constexpr size_t kMaxSinks = 6;
// A hidden tab with no download is closed after this long.
constexpr ULONGLONG kSinkLifetimeMs = 30000;

std::map<UINT_PTR, Webview*>& SweepTimers() {
  static std::map<UINT_PTR, Webview*> timers;
  return timers;
}

// The site an address belongs to, as siteOf in lib/services/redirect_guard.dart
// in the app: "dl3.example.com" -> "example.com", "a.example.co.uk" ->
// "example.co.uk". Empty for anything that isn't http(s).
std::string SiteOf(const std::wstring& wurl) {
  std::string url = util::Utf8FromUtf16(wurl.c_str());
  for (auto& c : url) {
    c = static_cast<char>(tolower(static_cast<unsigned char>(c)));
  }
  size_t start;
  if (url.rfind("http://", 0) == 0) {
    start = 7;
  } else if (url.rfind("https://", 0) == 0) {
    start = 8;
  } else {
    return "";
  }
  auto end = url.find_first_of("/?#", start);
  std::string host = url.substr(start, end == std::string::npos
                                           ? std::string::npos
                                           : end - start);
  const auto at = host.rfind('@');
  if (at != std::string::npos) {
    host = host.substr(at + 1);
  }
  if (!host.empty() && host[0] == '[') {
    return host.substr(0, host.find(']') + 1);
  }
  const auto colon = host.find(':');
  if (colon != std::string::npos) {
    host = host.substr(0, colon);
  }
  if (host.empty() ||
      host.find_first_not_of("0123456789.") == std::string::npos) {
    return host;
  }
  std::vector<std::string> labels;
  size_t from = 0;
  while (true) {
    const auto dot = host.find('.', from);
    labels.push_back(host.substr(from, dot == std::string::npos
                                           ? std::string::npos
                                           : dot - from));
    if (dot == std::string::npos) break;
    from = dot + 1;
  }
  if (labels.size() <= 2) {
    return host;
  }
  const auto& second = labels[labels.size() - 2];
  const bool country_pair =
      labels.back().size() == 2 &&
      (second == "co" || second == "com" || second == "net" ||
       second == "org" || second == "ac" || second == "gov" ||
       second == "edu");
  const size_t keep = country_pair ? 3 : 2;
  std::string site;
  for (size_t i = labels.size() - keep; i < labels.size(); ++i) {
    if (!site.empty()) site += '.';
    site += labels[i];
  }
  return site;
}

}  // namespace

void Webview::SetStayOn(std::vector<std::string> sites) {
  stay_on_ = std::move(sites);
}

// Pages that aren't web pages (about:blank, blob:, data:) stay where they are.
bool Webview::StaysOn(const std::wstring& url) const {
  if (stay_on_.empty()) {
    return true;
  }
  const auto site = SiteOf(url);
  if (site.empty()) {
    return true;
  }
  for (const auto& s : stay_on_) {
    if (s == site) return true;
  }
  return false;
}

void Webview::EmitPopupEvent(const char* kind, const std::wstring& url) {
  if (popup_event_callback_) {
    popup_event_callback_(kind, util::Utf8FromUtf16(url.c_str()));
  }
}

void Webview::HandleNewWindow(ICoreWebView2NewWindowRequestedEventArgs* args) {
  switch (popup_window_policy_) {
    case WebviewPopupWindowPolicy::Deny:
      args->put_Handled(TRUE);
      return;
    case WebviewPopupWindowPolicy::ShowInSameWindow:
      args->put_NewWindow(webview_.get());
      args->put_Handled(TRUE);
      return;
    case WebviewPopupWindowPolicy::Background:
      break;
    default:
      return;
  }
  wil::unique_cotaskmem_string uri;
  args->get_Uri(&uri);
  const std::wstring url = uri ? uri.get() : L"";
  if (stay_on_.empty() || (!url.empty() && url != L"about:blank" &&
                           StaysOn(url))) {
    args->put_NewWindow(webview_.get());
    args->put_Handled(TRUE);
    if (!stay_on_.empty()) {
      EmitPopupEvent("shown", url);
    }
    return;
  }
  if (sinks_.size() >= kMaxSinks) {
    args->put_Handled(TRUE);
    EmitPopupEvent("dropped", url);
    return;
  }
  wil::com_ptr<ICoreWebView2Deferral> deferral;
  if (FAILED(args->GetDeferral(deferral.put()))) {
    args->put_Handled(TRUE);
    return;
  }
  wil::com_ptr<ICoreWebView2NewWindowRequestedEventArgs> held(args);
  OpenSink(L"", L"", [held, deferral](ICoreWebView2* sink) {
    if (sink) {
      held->put_NewWindow(sink);
    }
    held->put_Handled(TRUE);
    deferral->Complete();
  });
}

// Opens a hidden tab. With [url] it goes there (sending [referrer], as the
// page that led there would have); otherwise [ready] is handed the new,
// unused view, for a popup to open in. [ready] gets null when it fails.
void Webview::OpenSink(const std::wstring& url, const std::wstring& referrer,
                       std::function<void(ICoreWebView2*)> ready) {
  auto webview2 = webview_.try_query<ICoreWebView2_2>();
  wil::com_ptr<ICoreWebView2Environment> env;
  if (sinks_.size() >= kMaxSinks || !webview2 ||
      FAILED(webview2->get_Environment(env.put()))) {
    if (ready) ready(nullptr);
    if (!url.empty()) EmitPopupEvent("dropped", url);
    return;
  }
  const int id = next_sink_id_++;
  // Reserved now, so the limit counts tabs still opening.
  sinks_[id].opened = GetTickCount64();
  auto alive = alive_;
  const auto hr = env->CreateCoreWebView2Controller(
      hwnd_,
      Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
          [this, alive, id, url, referrer, ready, env](
              HRESULT result, ICoreWebView2Controller* controller) -> HRESULT {
            if (!*alive) {
              if (controller) controller->Close();
              if (ready) ready(nullptr);
              return S_OK;
            }
            const auto it = sinks_.find(id);
            wil::com_ptr<ICoreWebView2> webview;
            if (FAILED(result) || !controller || it == sinks_.end() ||
                FAILED(controller->get_CoreWebView2(webview.put()))) {
              if (controller) controller->Close();
              sinks_.erase(id);
              if (ready) ready(nullptr);
              return S_OK;
            }
            controller->put_IsVisible(FALSE);
            it->second.controller = controller;
            it->second.webview = webview;
            AttachSink(id);
            if (ready) {
              ready(webview.get());
            } else if (!url.empty()) {
              auto env2 = env.try_query<ICoreWebView2Environment2>();
              auto view2 = webview.try_query<ICoreWebView2_2>();
              wil::com_ptr<ICoreWebView2WebResourceRequest> request;
              const std::wstring headers =
                  referrer.empty() ? L"" : L"Referer: " + referrer;
              if (env2 && view2 && !referrer.empty() &&
                  SUCCEEDED(env2->CreateWebResourceRequest(
                      url.c_str(), L"GET", nullptr, headers.c_str(),
                      request.put()))) {
                view2->NavigateWithWebResourceRequest(request.get());
              } else {
                webview->Navigate(url.c_str());
              }
            }
            return S_OK;
          })
          .Get());
  if (FAILED(hr)) {
    sinks_.erase(id);
    if (ready) ready(nullptr);
    return;
  }
  if (!sweep_timer_) {
    sweep_timer_ = SetTimer(nullptr, 0, 5000, &Webview::SweepProc);
    if (sweep_timer_) SweepTimers()[sweep_timer_] = this;
  }
}

void Webview::AttachSink(int id) {
  auto& sink = sinks_[id];
  auto webview = sink.webview;
  if (auto webview8 = webview.try_query<ICoreWebView2_8>()) {
    webview8->put_IsMuted(TRUE);
  }
  wil::com_ptr<ICoreWebView2Settings> settings;
  if (SUCCEEDED(webview->get_Settings(settings.put()))) {
    // Nobody can see a hidden tab's alert() to close it.
    settings->put_AreDefaultScriptDialogsEnabled(FALSE);
    settings->put_AreDevToolsEnabled(FALSE);
  }
  EventRegistrationToken token;
  // A hidden page that turns into one of the stayed-on sites' pages (a host
  // opening its own next step in a new tab) moves into this view.
  webview->add_NavigationStarting(
      Callback<ICoreWebView2NavigationStartingEventHandler>(
          [this, id](ICoreWebView2* sender,
                     ICoreWebView2NavigationStartingEventArgs* args)
              -> HRESULT {
            wil::unique_cotaskmem_string uri;
            if (FAILED(args->get_Uri(&uri)) || !uri) {
              return S_OK;
            }
            const std::wstring url = uri.get();
            if (SiteOf(url).empty()) {
              return S_OK;
            }
            const auto it = sinks_.find(id);
            if (!stay_on_.empty() && StaysOn(url)) {
              args->put_Cancel(TRUE);
              if (it != sinks_.end()) it->second.done = true;
              webview_->Navigate(url.c_str());
              EmitPopupEvent("shown", url);
            } else {
              EmitPopupEvent("hidden", url);
            }
            return S_OK;
          })
          .Get(),
      &token);
  webview->add_NewWindowRequested(
      Callback<ICoreWebView2NewWindowRequestedEventHandler>(
          [this](ICoreWebView2* sender,
                 ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
            HandleNewWindow(args);
            return S_OK;
          })
          .Get(),
      &token);
  if (auto webview4 = webview.try_query<ICoreWebView2_4>()) {
    webview4->add_DownloadStarting(
        Callback<ICoreWebView2DownloadStartingEventHandler>(
            [this, id](ICoreWebView2* sender,
                       ICoreWebView2DownloadStartingEventArgs* args)
                -> HRESULT { return HandleDownloadStarting(args, id); })
            .Get(),
        &token);
  }
}

// Closes hidden tabs that are done with: no download of theirs running, and
// either moved into this view or open longer than kSinkLifetimeMs. [all]
// closes every one.
void Webview::SweepSinks(bool all) {
  const auto now = GetTickCount64();
  for (auto it = sinks_.begin(); it != sinks_.end();) {
    bool downloading = false;
    for (const auto& [download, sink] : download_sinks_) {
      if (sink == it->first) downloading = true;
    }
    const bool closable =
        it->second.controller &&
        (all || (!downloading &&
                 (it->second.done ||
                  now - it->second.opened > kSinkLifetimeMs)));
    if (closable) {
      it->second.controller->Close();
      it = sinks_.erase(it);
    } else {
      ++it;
    }
  }
  if (sweep_timer_ && (all || sinks_.empty())) {
    KillTimer(nullptr, sweep_timer_);
    SweepTimers().erase(sweep_timer_);
    sweep_timer_ = 0;
  }
}

// static
void CALLBACK Webview::SweepProc(HWND, UINT, UINT_PTR timer, DWORD) {
  const auto it = SweepTimers().find(timer);
  if (it != SweepTimers().end()) {
    it->second->SweepSinks(false);
  }
}

void Webview::SetDownloadFolder(const std::string& folder) {
  download_folder_ = util::Utf16FromUtf8(folder);
}

bool Webview::CancelDownload(int id) {
  const auto it = downloads_.find(id);
  return it != downloads_.end() && SUCCEEDED(it->second->Cancel());
}

bool Webview::PauseDownload(int id) {
  const auto it = downloads_.find(id);
  return it != downloads_.end() && SUCCEEDED(it->second->Pause());
}

bool Webview::ResumeDownload(int id) {
  const auto it = downloads_.find(id);
  return it != downloads_.end() && SUCCEEDED(it->second->Resume());
}

HRESULT Webview::HandleDownloadStarting(
    ICoreWebView2DownloadStartingEventArgs* args, int sink) {
  if (download_folder_.empty()) {
    return S_OK;
  }

  wil::com_ptr<ICoreWebView2DownloadOperation> operation;
  if (FAILED(args->get_DownloadOperation(operation.put()))) {
    return S_OK;
  }

  wil::unique_cotaskmem_string uri;
  operation->get_Uri(&uri);
  const std::wstring address = uri ? uri.get() : L"";

  // The browser retries a dropped download by itself, and every
  // try arrives here as a new operation. It's still the same
  // download, so it keeps its id and its file.
  const auto known = download_ids_.find(address);
  const bool retry = known != download_ids_.end();
  int id;
  if (retry) {
    id = known->second;
    args->put_ResultFilePath(download_paths_[id].c_str());
    earlier_tries_[id].push_back(downloads_[id]);
  } else {
    wil::unique_cotaskmem_string suggested;
    args->get_ResultFilePath(&suggested);
    std::wstring name = suggested.get();
    const auto slash = name.find_last_of(L"\\/");
    if (slash != std::wstring::npos) {
      name = name.substr(slash + 1);
    }
    // No ":" (it would write to a hidden stream of another
    // file) or control characters.
    for (auto& c : name) {
      if (c == L':' || c < 0x20) {
        c = L'_';
      }
    }
    if (name.empty()) {
      name = L"download";
    }

    // Never replace a file that's already there.
    const auto dot = name.find_last_of(L'.');
    const auto stem = name.substr(0, dot);
    const auto extension =
        dot == std::wstring::npos ? L"" : name.substr(dot);
    auto path = download_folder_ + L"\\" + name;
    for (int n = 1; GetFileAttributesW(path.c_str()) !=
                    INVALID_FILE_ATTRIBUTES;
         ++n) {
      path = download_folder_ + L"\\" + stem + L" (" +
             std::to_wstring(n) + L")" + extension;
    }
    args->put_ResultFilePath(path.c_str());

    id = next_download_id_++;
    download_ids_[address] = id;
    download_paths_[id] = path;
  }
  args->put_Handled(TRUE);
  if (sink > 0) {
    download_sinks_[id] = sink;
  }

  downloads_[id] = operation;
  EmitDownloadEvent(id,
                    retry ? WebviewDownloadState::Restarted
                          : WebviewDownloadState::Started,
                    operation.get());

  auto last_tick = std::make_shared<ULONGLONG>(0);
  EventRegistrationToken token;
  operation->add_BytesReceivedChanged(
      Callback<ICoreWebView2BytesReceivedChangedEventHandler>(
          [this, id, last_tick](
              ICoreWebView2DownloadOperation* sender,
              IUnknown* args) -> HRESULT {
            const auto now = GetTickCount64();
            if (now - *last_tick >= 250) {
              *last_tick = now;
              EmitDownloadEvent(id, WebviewDownloadState::Progress,
                                sender);
            }
            return S_OK;
          })
          .Get(),
      &token);
  operation->add_StateChanged(
      Callback<ICoreWebView2StateChangedEventHandler>(
          [this, id, address](
              ICoreWebView2DownloadOperation* sender,
              IUnknown* args) -> HRESULT {
            COREWEBVIEW2_DOWNLOAD_STATE state;
            sender->get_State(&state);
            if (state ==
                COREWEBVIEW2_DOWNLOAD_STATE_IN_PROGRESS) {
              return S_OK;
            }
            EmitDownloadEvent(
                id,
                state == COREWEBVIEW2_DOWNLOAD_STATE_COMPLETED
                    ? WebviewDownloadState::Completed
                    : WebviewDownloadState::Interrupted,
                sender);
            downloads_.erase(id);
            earlier_tries_.erase(id);
            download_paths_.erase(id);
            download_ids_.erase(address);
              download_sinks_.erase(id);
            return S_OK;
          })
          .Get(),
      &token);
  return S_OK;
}

void Webview::RegisterEventHandlers() {
  if (!webview_) {
    return;
  }

  webview_->add_ContentLoading(
      Callback<ICoreWebView2ContentLoadingEventHandler>(
          [this](ICoreWebView2* sender, IUnknown* args) -> HRESULT {
            if (loading_state_changed_callback_) {
              loading_state_changed_callback_(WebviewLoadingState::Loading);
            }

            return S_OK;
          })
          .Get(),
      &event_registrations_.content_loading_token_);

  webview_->add_NavigationCompleted(
      Callback<ICoreWebView2NavigationCompletedEventHandler>(
          [this](ICoreWebView2* sender,
                 ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
            BOOL is_success;
            args->get_IsSuccess(&is_success);
            if (!is_success && on_load_error_callback_) {
              COREWEBVIEW2_WEB_ERROR_STATUS web_error_status;
              args->get_WebErrorStatus(&web_error_status);
              on_load_error_callback_(web_error_status);
            }

            if (loading_state_changed_callback_) {
              loading_state_changed_callback_(
                  WebviewLoadingState::NavigationCompleted);
            }

            return S_OK;
          })
          .Get(),
      &event_registrations_.navigation_completed_token_);

  webview_->add_HistoryChanged(
      Callback<ICoreWebView2HistoryChangedEventHandler>(
          [this](ICoreWebView2* sender, IUnknown* args) -> HRESULT {
            if (history_changed_callback_) {
              BOOL can_go_back;
              BOOL can_go_forward;
              sender->get_CanGoBack(&can_go_back);
              sender->get_CanGoForward(&can_go_forward);
              history_changed_callback_({can_go_back, can_go_forward});
            }

            return S_OK;
          })
          .Get(),
      &event_registrations_.history_changed_token_);

  webview_->add_SourceChanged(
      Callback<ICoreWebView2SourceChangedEventHandler>(
          [this](ICoreWebView2* sender, IUnknown* args) -> HRESULT {
            LPWSTR wurl;
            if (url_changed_callback_ && webview_->get_Source(&wurl) == S_OK) {
              std::string url = util::Utf8FromUtf16(wurl);
              url_changed_callback_(url);
            }

            return S_OK;
          })
          .Get(),
      &event_registrations_.source_changed_token_);

  webview_->add_DocumentTitleChanged(
      Callback<ICoreWebView2DocumentTitleChangedEventHandler>(
          [this](ICoreWebView2* sender, IUnknown* args) -> HRESULT {
            LPWSTR wtitle;
            if (document_title_changed_callback_ &&
                webview_->get_DocumentTitle(&wtitle) == S_OK) {
              std::string title = util::Utf8FromUtf16(wtitle);
              document_title_changed_callback_(title);
            }

            return S_OK;
          })
          .Get(),
      &event_registrations_.document_title_changed_token_);

  if (composition_controller_) composition_controller_->add_CursorChanged(
      Callback<ICoreWebView2CursorChangedEventHandler>(
          [this](ICoreWebView2CompositionController* sender,
                 IUnknown* args) -> HRESULT {
            HCURSOR cursor;
            if (cursor_changed_callback_ &&
                sender->get_Cursor(&cursor) == S_OK) {
              cursor_changed_callback_(cursor);
            }
            return S_OK;
          })
          .Get(),
      &event_registrations_.cursor_changed_token_);

  webview_controller_->add_GotFocus(
      Callback<ICoreWebView2FocusChangedEventHandler>(
          [this](ICoreWebView2Controller* sender, IUnknown* args) -> HRESULT {
            if (focus_changed_callback_) {
              focus_changed_callback_(true);
            }
            return S_OK;
          })
          .Get(),
      &event_registrations_.got_focus_token_);

  webview_controller_->add_LostFocus(
      Callback<ICoreWebView2FocusChangedEventHandler>(
          [this](ICoreWebView2Controller* sender, IUnknown* args) -> HRESULT {
            if (focus_changed_callback_) {
              focus_changed_callback_(false);
            }
            return S_OK;
          })
          .Get(),
      &event_registrations_.lost_focus_token_);

  webview_->add_WebMessageReceived(
      Callback<ICoreWebView2WebMessageReceivedEventHandler>(
          [this](ICoreWebView2* sender,
                 ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
            wil::unique_cotaskmem_string wmessage;
            if (web_message_received_callback_ &&
                args->get_WebMessageAsJson(&wmessage) == S_OK) {
              const std::string message = util::Utf8FromUtf16(wmessage.get());
              web_message_received_callback_(message);
            }

            return S_OK;
          })
          .Get(),
      &event_registrations_.web_message_received_token_);

  webview_->add_PermissionRequested(
      Callback<ICoreWebView2PermissionRequestedEventHandler>(
          [this](ICoreWebView2* sender,
                 ICoreWebView2PermissionRequestedEventArgs* args) -> HRESULT {
            if (!permission_requested_callback_) {
              return S_OK;
            }

            wil::unique_cotaskmem_string wuri;
            COREWEBVIEW2_PERMISSION_KIND kind =
                COREWEBVIEW2_PERMISSION_KIND_UNKNOWN_PERMISSION;
            BOOL is_user_initiated = false;

            if (args->get_Uri(&wuri) == S_OK &&
                args->get_PermissionKind(&kind) == S_OK &&
                args->get_IsUserInitiated(&is_user_initiated) == S_OK) {
              wil::com_ptr<ICoreWebView2Deferral> deferral;
              args->GetDeferral(deferral.put());

              const std::string uri = util::Utf8FromUtf16(wuri.get());
              permission_requested_callback_(
                  uri, CW2PermissionKindToPermissionKind(kind),
                  is_user_initiated == TRUE,
                  [deferral = std::move(deferral),
                   args = std::move(args)](WebviewPermissionState state) {
                    args->put_State(
                        WebViewPermissionStateToCW2PermissionState(state));
                    deferral->Complete();
                  });
            }

            return S_OK;
          })
          .Get(),
      &event_registrations_.permission_requested_token_);

  webview_->add_NewWindowRequested(
      Callback<ICoreWebView2NewWindowRequestedEventHandler>(
          [this](ICoreWebView2* sender,
                 ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
            HandleNewWindow(args);
            return S_OK;
          })
          .Get(),
      &event_registrations_.new_windows_requested_token_);

  // Newer than the runtime on some machines, so it's looked up rather than
  // assumed. Without it, downloads behave as they do in a browser.
  if (auto webview4 = webview_.try_query<ICoreWebView2_4>()) {
    webview4->add_DownloadStarting(
        Callback<ICoreWebView2DownloadStartingEventHandler>(
            [this](ICoreWebView2* sender,
                   ICoreWebView2DownloadStartingEventArgs* args) -> HRESULT {
              return HandleDownloadStarting(args, 0);
            })
            .Get(),
        &event_registrations_.download_starting_token_);
  }

  // Under the Background policy, a page that would leave the sites this view
  // stays on (an ad taking over after a Download click) opens in a hidden tab
  // instead, so the host's page and its countdown stay where they were.
  webview_->add_NavigationStarting(
      Callback<ICoreWebView2NavigationStartingEventHandler>(
          [this](ICoreWebView2* sender,
                 ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
            if (popup_window_policy_ != WebviewPopupWindowPolicy::Background ||
                stay_on_.empty()) {
              return S_OK;
            }
            wil::unique_cotaskmem_string uri;
            if (FAILED(args->get_Uri(&uri)) || !uri) {
              return S_OK;
            }
            const std::wstring url = uri.get();
            if (StaysOn(url)) {
              return S_OK;
            }
            args->put_Cancel(TRUE);
            wil::unique_cotaskmem_string source;
            sender->get_Source(&source);
            OpenSink(url, source ? source.get() : L"", nullptr);
            EmitPopupEvent("redirect", url);
            return S_OK;
          })
          .Get(),
      &event_registrations_.navigation_starting_token_);

  webview_->add_ContainsFullScreenElementChanged(
      Callback<ICoreWebView2ContainsFullScreenElementChangedEventHandler>(
          [this](ICoreWebView2* sender, IUnknown* args) -> HRESULT {
            BOOL flag = FALSE;
            if (contains_fullscreen_element_changed_callback_ &&
                SUCCEEDED(sender->get_ContainsFullScreenElement(&flag))) {
              contains_fullscreen_element_changed_callback_(flag);
            }
            return S_OK;
          })
          .Get(),
      &event_registrations_.contains_fullscreen_element_changed_token_);
}

void Webview::SetSurfaceSize(size_t width, size_t height, float scale_factor) {
  if (!IsValid()) {
    return;
  }

  if (surface_ && width > 0 && height > 0) {
    scale_factor_ = scale_factor;
    auto scaled_width = width * scale_factor;
    auto scaled_height = height * scale_factor;

    RECT bounds;
    bounds.left = 0;
    bounds.top = 0;
    bounds.right = static_cast<LONG>(scaled_width);
    bounds.bottom = static_cast<LONG>(scaled_height);

    surface_->put_Size({scaled_width, scaled_height});
    webview_controller_->put_RasterizationScale(scale_factor);
    if (webview_controller_->put_Bounds(bounds) != S_OK) {
      std::cerr << "Setting webview bounds failed." << std::endl;
    }

    if (surface_size_changed_callback_) {
      surface_size_changed_callback_(width, height);
    }
  }
}

bool Webview::OpenDevTools() {
  if (!IsValid()) {
    return false;
  }
  webview_->OpenDevToolsWindow();
  return true;
}

bool Webview::ClearCookies() {
  if (!IsValid()) {
    return false;
  }
  return webview_->CallDevToolsProtocolMethod(L"Network.clearBrowserCookies",
                                              L"{}", nullptr) == S_OK;
}

bool Webview::ClearCache() {
  if (!IsValid()) {
    return false;
  }
  return webview_->CallDevToolsProtocolMethod(L"Network.clearBrowserCache",
                                              L"{}", nullptr) == S_OK;
}

bool Webview::SetCacheDisabled(bool disabled) {
  if (!IsValid()) {
    return false;
  }
  std::string json = std::format("{{\"disableCache\":{}}}", disabled);
  return webview_->CallDevToolsProtocolMethod(L"Network.setCacheDisabled",
                                              util::Utf16FromUtf8(json).c_str(),
                                              nullptr) == S_OK;
}

void Webview::SetPopupWindowPolicy(WebviewPopupWindowPolicy policy) {
  popup_window_policy_ = policy;
}

bool Webview::SetUserAgent(const std::string& user_agent) {
  if (settings2_) {
    return settings2_->put_UserAgent(util::Utf16FromUtf8(user_agent).c_str()) ==
           S_OK;
  }
  return false;
}

bool Webview::SetBackgroundColor(int32_t color) {
  if (!IsValid()) {
    return false;
  }

  COREWEBVIEW2_COLOR webview_color;
  ConvertColor(webview_color, color);

  // Semi-transparent backgrounds are not supported.
  // Valid alpha values are 0 or 255.
  if (webview_color.A > 0) {
    webview_color.A = 0xFF;
  }

  return webview_controller_->put_DefaultBackgroundColor(webview_color) == S_OK;
}

bool Webview::SetZoomFactor(double factor) {
  if (!IsValid()) {
    return false;
  }
  return webview_controller_->put_ZoomFactor(factor) == S_OK;
}

void Webview::SetCursorPos(double x, double y) {
  if (!IsValid() || IsWindowed()) {
    return;
  }

  POINT point;
  point.x = static_cast<LONG>(x * scale_factor_);
  point.y = static_cast<LONG>(y * scale_factor_);
  last_cursor_pos_ = point;

  // https://docs.microsoft.com/en-us/microsoft-edge/webview2/reference/win32/icorewebview2?view=webview2-1.0.774.44
  composition_controller_->SendMouseInput(
      COREWEBVIEW2_MOUSE_EVENT_KIND::COREWEBVIEW2_MOUSE_EVENT_KIND_MOVE,
      virtual_keys_.state(), 0, point);
}

void Webview::SetPointerUpdate(int32_t pointer,
                               WebviewPointerEventKind eventKind, double x,
                               double y, double size, double pressure) {
  if (!IsValid() || IsWindowed()) {
    return;
  }

  COREWEBVIEW2_POINTER_EVENT_KIND event =
      COREWEBVIEW2_POINTER_EVENT_KIND_UPDATE;
  UINT32 pointerFlags = POINTER_FLAG_NONE;
  switch (eventKind) {
    case WebviewPointerEventKind::Activate:
      event = COREWEBVIEW2_POINTER_EVENT_KIND_ACTIVATE;
      break;
    case WebviewPointerEventKind::Down:
      event = COREWEBVIEW2_POINTER_EVENT_KIND_DOWN;
      pointerFlags =
          POINTER_FLAG_DOWN | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT;
      break;
    case WebviewPointerEventKind::Enter:
      event = COREWEBVIEW2_POINTER_EVENT_KIND_ENTER;
      break;
    case WebviewPointerEventKind::Leave:
      event = COREWEBVIEW2_POINTER_EVENT_KIND_LEAVE;
      break;
    case WebviewPointerEventKind::Up:
      event = COREWEBVIEW2_POINTER_EVENT_KIND_UP;
      pointerFlags = POINTER_FLAG_UP;
      break;
    case WebviewPointerEventKind::Update:
      event = COREWEBVIEW2_POINTER_EVENT_KIND_UPDATE;
      pointerFlags =
          POINTER_FLAG_UPDATE | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT;
      break;
  }

  POINT point;
  point.x = static_cast<LONG>(x * scale_factor_);
  point.y = static_cast<LONG>(y * scale_factor_);

  RECT rect;
  rect.left = point.x - 2;
  rect.right = point.x + 2;
  rect.top = point.y - 2;
  rect.bottom = point.y + 2;

  host_->CreateWebViewPointerInfo(
      [this, pointer, event, pointerFlags, point, rect, pressure](
          wil::com_ptr<ICoreWebView2PointerInfo> pointerInfo,
          std::unique_ptr<WebviewCreationError> error) {
        if (pointerInfo) {
          ICoreWebView2PointerInfo* pInfo = pointerInfo.get();
          pInfo->put_PointerId(pointer);
          pInfo->put_PointerKind(PT_TOUCH);
          pInfo->put_PointerFlags(pointerFlags);
          pInfo->put_TouchFlags(TOUCH_FLAG_NONE);
          pInfo->put_TouchMask(TOUCH_MASK_CONTACTAREA | TOUCH_MASK_PRESSURE);
          pInfo->put_TouchPressure(
              std::clamp((UINT32)(pressure == 0.0 ? 1024 : 1024 * pressure),
                         (UINT32)0, (UINT32)1024));
          pInfo->put_PixelLocationRaw(point);
          pInfo->put_TouchContactRaw(rect);
          composition_controller_->SendPointerInput(event, pInfo);
        }
      });
}

void Webview::SetPointerButtonState(WebviewPointerButton button, bool is_down) {
  if (!IsValid() || IsWindowed()) {
    return;
  }

  COREWEBVIEW2_MOUSE_EVENT_KIND kind;
  switch (button) {
    case WebviewPointerButton::Primary:
      virtual_keys_.set_isLeftButtonDown(is_down);
      kind = is_down ? COREWEBVIEW2_MOUSE_EVENT_KIND_LEFT_BUTTON_DOWN
                     : COREWEBVIEW2_MOUSE_EVENT_KIND_LEFT_BUTTON_UP;
      break;
    case WebviewPointerButton::Secondary:
      virtual_keys_.set_isRightButtonDown(is_down);
      kind = is_down ? COREWEBVIEW2_MOUSE_EVENT_KIND_RIGHT_BUTTON_DOWN
                     : COREWEBVIEW2_MOUSE_EVENT_KIND_RIGHT_BUTTON_UP;
      break;
    case WebviewPointerButton::Tertiary:
      virtual_keys_.set_isMiddleButtonDown(is_down);
      kind = is_down ? COREWEBVIEW2_MOUSE_EVENT_KIND_MIDDLE_BUTTON_DOWN
                     : COREWEBVIEW2_MOUSE_EVENT_KIND_MIDDLE_BUTTON_UP;
      break;
    default:
      kind = static_cast<COREWEBVIEW2_MOUSE_EVENT_KIND>(0);
  }

  composition_controller_->SendMouseInput(kind, virtual_keys_.state(), 0,
                                          last_cursor_pos_);
}

void Webview::SendScroll(double delta, bool horizontal) {
  // delta * 6 gives me a multiple of WHEEL_DELTA (120)
  constexpr auto kScrollMultiplier = 6;

  auto offset = static_cast<short>(delta * kScrollMultiplier);

  POINT point;
  point.x = 0;
  point.y = 0;

  if (horizontal) {
    composition_controller_->SendMouseInput(
        COREWEBVIEW2_MOUSE_EVENT_KIND_HORIZONTAL_WHEEL, virtual_keys_.state(),
        offset, point);
  } else {
    composition_controller_->SendMouseInput(COREWEBVIEW2_MOUSE_EVENT_KIND_WHEEL,
                                            virtual_keys_.state(), offset,
                                            point);
  }
}

void Webview::SetScrollDelta(double delta_x, double delta_y) {
  if (!IsValid() || IsWindowed()) {
    return;
  }

  if (delta_x != 0.0) {
    SendScroll(delta_x, true);
  }
  if (delta_y != 0.0) {
    SendScroll(delta_y, false);
  }
}

void Webview::LoadUrl(const std::string& url) {
  if (IsValid()) {
    webview_->Navigate(util::Utf16FromUtf8(url).c_str());
  }
}

void Webview::LoadStringContent(const std::string& content) {
  if (IsValid()) {
    webview_->NavigateToString(util::Utf16FromUtf8(content).c_str());
  }
}

bool Webview::Stop() {
  if (!IsValid()) {
    return false;
  }
  return SUCCEEDED(webview_->CallDevToolsProtocolMethod(L"Page.stopLoading",
                                                        L"{}", nullptr));
}

bool Webview::Reload() {
  if (!IsValid()) {
    return false;
  }
  return SUCCEEDED(webview_->Reload());
}

bool Webview::GoBack() {
  if (!IsValid()) {
    return false;
  }
  return SUCCEEDED(webview_->GoBack());
}

bool Webview::GoForward() {
  if (!IsValid()) {
    return false;
  }
  return SUCCEEDED(webview_->GoForward());
}

void Webview::AddScriptToExecuteOnDocumentCreated(
    const std::string& script,
    AddScriptToExecuteOnDocumentCreatedCallback callback) {
  if (IsValid()) {
    if (SUCCEEDED(webview_->AddScriptToExecuteOnDocumentCreated(
            util::Utf16FromUtf8(script).c_str(),
            Callback<
                ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler>(
                [callback](HRESULT result, LPCWSTR wsid) -> HRESULT {
                  std::string sid = util::Utf8FromUtf16(wsid);
                  callback(SUCCEEDED(result), sid);
                  return S_OK;
                })
                .Get()))) {
      return;
    }
  }

  callback(false, std::string());
}

void Webview::RemoveScriptToExecuteOnDocumentCreated(
    const std::string& script_id) {
  if (IsValid()) {
    webview_->RemoveScriptToExecuteOnDocumentCreated(
        util::Utf16FromUtf8(script_id).c_str());
  }
}

void Webview::ExecuteScript(const std::string& script,
                            ScriptExecutedCallback callback) {
  if (IsValid()) {
    if (SUCCEEDED(webview_->ExecuteScript(
            util::Utf16FromUtf8(script).c_str(),
            Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
                [callback](HRESULT result, LPCWSTR json_result_object) {
                  callback(SUCCEEDED(result),
                           util::Utf8FromUtf16(json_result_object));
                  return S_OK;
                })
                .Get()))) {
      return;
    }
  }

  callback(false, std::string());
}

bool Webview::PostWebMessage(const std::string& json) {
  if (!IsValid()) {
    return false;
  }
  return webview_->PostWebMessageAsJson(util::Utf16FromUtf8(json).c_str()) ==
         S_OK;
}

bool Webview::Suspend() {
  if (!IsValid()) {
    return false;
  }

  wil::com_ptr<ICoreWebView2_3> webview;
  webview = webview_.query<ICoreWebView2_3>();
  if (!webview) {
    return false;
  }

  webview_controller_->put_IsVisible(false);
  return webview->TrySuspend(
             Callback<ICoreWebView2TrySuspendCompletedHandler>(
                 [](HRESULT error_code, BOOL is_successful) -> HRESULT {
                   return S_OK;
                 })
                 .Get()) == S_OK;
}

bool Webview::Resume() {
  if (!IsValid()) {
    return false;
  }

  wil::com_ptr<ICoreWebView2_3> webview;
  webview = webview_.query<ICoreWebView2_3>();
  if (!webview) {
    return false;
  }
  return webview->Resume() == S_OK &&
         webview_controller_->put_IsVisible(true) == S_OK;
}

bool Webview::SetVirtualHostNameMapping(
    const std::string& hostName, const std::string& path,
    WebviewHostResourceAccessKind accessKind) {
  if (!IsValid()) {
    return false;
  }

  wil::com_ptr<ICoreWebView2_3> webview;
  webview = webview_.query<ICoreWebView2_3>();
  if (!webview) {
    return false;
  }

  COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND accessKindIntValue =
      COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_DENY;
  switch (accessKind) {
    case WebviewHostResourceAccessKind::Allow:
      accessKindIntValue = COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_ALLOW;
      break;
    case WebviewHostResourceAccessKind::DenyCors:
      accessKindIntValue = COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_DENY_CORS;
      break;
    case WebviewHostResourceAccessKind::Deny:
      accessKindIntValue = COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_DENY;
      break;
  }

  return webview->SetVirtualHostNameToFolderMapping(
      util::Utf16FromUtf8(hostName).c_str(), util::Utf16FromUtf8(path).c_str(),
      accessKindIntValue);
}

bool Webview::ClearVirtualHostNameMapping(const std::string& hostName) {
  if (!IsValid()) {
    return false;
  }

  wil::com_ptr<ICoreWebView2_3> webview;
  webview = webview_.query<ICoreWebView2_3>();
  if (!webview) {
    return false;
  }

  return webview->ClearVirtualHostNameToFolderMapping(
      util::Utf16FromUtf8(hostName).c_str());
}
