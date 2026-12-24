#include "flutter_window.h"

#include <optional>
#include <shobjidl.h>
#include <flutter/standard_method_codec.h>
#include "utils.h"

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  folder_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "ide/folders",
      &flutter::StandardMethodCodec::GetInstance());
  folder_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "pick") {
          result->NotImplemented();
          return;
        }
        IFileOpenDialog* dialog = nullptr;
        HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                                      IID_PPV_ARGS(&dialog));
        if (FAILED(hr)) {
          result->Error("folder_dialog", "Could not open the folder browser.");
          return;
        }
        FILEOPENDIALOGOPTIONS options;
        hr = dialog->GetOptions(&options);
        if (SUCCEEDED(hr)) {
          hr = dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM);
        }
        if (SUCCEEDED(hr)) hr = dialog->SetTitle(L"Open folder");
        if (SUCCEEDED(hr)) hr = dialog->Show(GetHandle());
        if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
          dialog->Release();
          result->Success();
          return;
        }
        IShellItem* item = nullptr;
        PWSTR path = nullptr;
        if (SUCCEEDED(hr)) hr = dialog->GetResult(&item);
        if (SUCCEEDED(hr)) hr = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
        if (SUCCEEDED(hr) && path) {
          const std::string selected = Utf8FromUtf16(path);
          CoTaskMemFree(path);
          item->Release();
          dialog->Release();
          result->Success(flutter::EncodableValue(selected));
          return;
        }
        if (item) item->Release();
        dialog->Release();
        result->Error("folder_dialog", "Could not read the selected folder.");
      });
  shortcut_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "ide/shortcuts",
      &flutter::StandardMethodCodec::GetInstance());
  shortcut_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "editorFocus") {
          const auto* value = call.arguments();
          editor_input_ = value && std::holds_alternative<bool>(*value) && std::get<bool>(*value);
          result->Success();
        } else if (call.method_name() == "shortcuts") {
          const auto* value = call.arguments();
          custom_shortcuts_.clear();
          if (value && std::holds_alternative<flutter::EncodableMap>(*value)) {
            for (const auto& item : std::get<flutter::EncodableMap>(*value)) {
              if (std::holds_alternative<std::string>(item.first)) {
                int key = 0;
                if (std::holds_alternative<int32_t>(item.second)) key = std::get<int32_t>(item.second);
                else if (std::holds_alternative<int64_t>(item.second)) key = static_cast<int>(std::get<int64_t>(item.second));
                if (key) custom_shortcuts_[key] = std::get<std::string>(item.first);
              }
            }
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  shortcut_channel_.reset();
  folder_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

bool FlutterWindow::HandleShortcut(const MSG& message) {
  if (!shortcut_channel_ || !message.hwnd ||
      ::GetAncestor(message.hwnd, GA_ROOT) != GetHandle()) return false;
  if (message.message == WM_LBUTTONDOWN || message.message == WM_RBUTTONDOWN) {
    editor_input_ = false;
    return false;
  }
  auto send = [this](const char* action, const std::string& text = std::string()) {
    flutter::EncodableMap data;
    data[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
    data[flutter::EncodableValue("text")] = flutter::EncodableValue(text);
    shortcut_channel_->InvokeMethod("editorKey",
        std::make_unique<flutter::EncodableValue>(data));
  };
  if (editor_input_ && message.message == WM_CHAR) {
    const wchar_t ch = static_cast<wchar_t>(message.wParam);
    if (ch < 32) return true;
    if (ch >= 0xD800 && ch <= 0xDBFF) { pending_surrogate_ = ch; return true; }
    wchar_t chars[3] = {ch, 0, 0};
    if (pending_surrogate_ && ch >= 0xDC00 && ch <= 0xDFFF) {
      chars[0] = pending_surrogate_; chars[1] = ch;
    }
    pending_surrogate_ = 0;
    send("type", Utf8FromUtf16(chars));
    return true;
  }
  if (message.message != WM_KEYDOWN) return false;
  const bool control = (::GetKeyState(VK_CONTROL) & 0x8000) != 0;
  const bool shift = (::GetKeyState(VK_SHIFT) & 0x8000) != 0;
  const bool alt = (::GetKeyState(VK_MENU) & 0x8000) != 0;
  const int chord = static_cast<int>(message.wParam) | (control ? 0x100 : 0) |
      (shift ? 0x200 : 0) | (alt ? 0x400 : 0);
  const auto custom = custom_shortcuts_.find(chord);
  if (custom != custom_shortcuts_.end()) {
    editor_input_ = false;
    if ((message.lParam & (1LL << 30)) == 0) {
      shortcut_channel_->InvokeMethod("shortcut",
          std::make_unique<flutter::EncodableValue>(custom->second));
    }
    return true;
  }
  const char* command = nullptr;
  if (!alt && control && message.wParam == 'P') command = shift ? "palette" : "quickOpen";
  else if (!alt && control && message.wParam == 'G') command = "line";
  else if (!alt && control && message.wParam == 'S') command = "save";
  else if (!alt && control && message.wParam == VK_OEM_3) command = "terminal";
  else if (!alt && control && message.wParam == VK_OEM_5) command = "split";
  else if (!alt && !control && message.wParam == VK_F12) command = shift ? "references" : "definition";
  if (command) {
    for (const auto& binding : custom_shortcuts_) {
      if (binding.second == command) return true;
    }
    if (command != std::string("save")) editor_input_ = false;
    if ((message.lParam & (1LL << 30)) == 0) {
      shortcut_channel_->InvokeMethod("shortcut",
          std::make_unique<flutter::EncodableValue>(std::string(command)));
    }
    return true;
  }
  if (!editor_input_ || alt) return false;
  const char* action = nullptr;
  if (control) {
    switch (message.wParam) {
      case 'A': action = "selectAll"; break;
      case 'C': action = "copy"; break;
      case 'X': action = "cut"; break;
      case 'V': action = "paste"; break;
      case 'Z': action = shift ? "redo" : "undo"; break;
      case 'Y': action = "redo"; break;
      case 'F': action = "find"; break;
      case 'H': action = "replace"; break;
      case VK_LEFT: action = "wordLeft"; break;
      case VK_RIGHT: action = "wordRight"; break;
    }
  } else {
    switch (message.wParam) {
      case VK_LEFT: action = shift ? "cursorLeftSelect" : "cursorLeft"; break;
      case VK_RIGHT: action = shift ? "cursorRightSelect" : "cursorRight"; break;
      case VK_UP: action = shift ? "cursorUpSelect" : "cursorUp"; break;
      case VK_DOWN: action = shift ? "cursorDownSelect" : "cursorDown"; break;
      case VK_HOME: action = shift ? "cursorHomeSelect" : "cursorHome"; break;
      case VK_END: action = shift ? "cursorEndSelect" : "cursorEnd"; break;
      case VK_PRIOR: action = "cursorPageUp"; break;
      case VK_NEXT: action = "cursorPageDown"; break;
      case VK_BACK: action = "deleteLeft"; break;
      case VK_DELETE: action = "deleteRight"; break;
      case VK_RETURN: action = "enter"; break;
      case VK_TAB: action = "tab"; break;
    }
  }
  if (action) { send(action); return true; }
  if (!control) {
    ::TranslateMessage(&message);
    return true;
  }
  return false;
}
