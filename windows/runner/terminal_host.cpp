#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <string>
#include <cstdio>
#include <vector>

static HANDLE host_input;
static HANDLE host_output;
static HANDLE input_pipe;
static HANDLE output_pipe;
static HANDLE child_process;
static HPCON console_handle;

static bool WriteInput(const std::string& data) {
  DWORD written = 0;
  size_t offset = 0;
  while (offset < data.size()) {
    if (!WriteFile(input_pipe, data.data() + offset, static_cast<DWORD>(data.size() - offset), &written, nullptr) || !written) {
      std::fprintf(stderr, "Terminal input write failed: %lu\n", GetLastError());
      return false;
    }
    offset += written;
  }
  return true;
}

static bool ReadExact(void* destination, DWORD size) {
  auto* bytes = static_cast<unsigned char*>(destination);
  DWORD offset = 0, count = 0;
  while (offset < size) {
    if (!ReadFile(host_input, bytes + offset, size - offset, &count, nullptr) || !count) {
      std::fprintf(stderr, "Terminal input closed or failed: %lu\n", GetLastError());
      return false;
    }
    offset += count;
  }
  return true;
}

DWORD WINAPI RelayInput(void*) {
  unsigned char header[5];
  while (ReadExact(header, sizeof(header))) {
    const DWORD length = static_cast<DWORD>(header[1]) |
      (static_cast<DWORD>(header[2]) << 8) | (static_cast<DWORD>(header[3]) << 16) |
      (static_cast<DWORD>(header[4]) << 24);
    if (length > 1048576) break;
    std::string payload(length, '\0');
    if (length && !ReadExact(payload.data(), length)) break;
    if (header[0] == 0) {
      if (!WriteInput(payload)) break;
    } else if (header[0] == 1) {
      int cols = 0, rows = 0;
      if (sscanf_s(payload.c_str(), "%d;%d", &cols, &rows) == 2 &&
          cols > 0 && cols < 1000 && rows > 0 && rows < 1000) {
        COORD size = {static_cast<SHORT>(cols), static_cast<SHORT>(rows)};
        ResizePseudoConsole(console_handle, size);
      }
    }
  }
  CloseHandle(input_pipe);
  return 0;
}

DWORD WINAPI CloseConsoleWhenDone(void*) {
  WaitForSingleObject(child_process, INFINITE);
  ClosePseudoConsole(console_handle);
  return 0;
}

int wmain(int argc, wchar_t** argv) {
  if (argc < 2) return 1;
  host_input = GetStdHandle(STD_INPUT_HANDLE);
  host_output = GetStdHandle(STD_OUTPUT_HANDLE);
  HANDLE host_error = GetStdHandle(STD_ERROR_HANDLE);
  HANDLE pty_input_read, pty_output_write;
  if (!CreatePipe(&pty_input_read, &input_pipe, nullptr, 0) ||
      !CreatePipe(&output_pipe, &pty_output_write, nullptr, 0)) return 2;
  COORD size = {120, 30};
  if (FAILED(CreatePseudoConsole(size, pty_input_read, pty_output_write, 0, &console_handle))) return 3;
  SIZE_T bytes = 0;
  InitializeProcThreadAttributeList(nullptr, 1, 0, &bytes);
  std::vector<unsigned char> storage(bytes);
  auto attrs = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
  if (!InitializeProcThreadAttributeList(attrs, 1, 0, &bytes) ||
      !UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
          console_handle, sizeof(console_handle), nullptr, nullptr)) return 4;
  STARTUPINFOEXW startup = {};
  startup.StartupInfo.cb = sizeof(startup);
  startup.lpAttributeList = attrs;
  PROCESS_INFORMATION child = {};
  std::wstring command = argv[1];
  std::vector<wchar_t> mutable_command(command.begin(), command.end());
  mutable_command.push_back(0);
  // Prevent a redirected parent stream from being inherited by the console client.
  SetStdHandle(STD_INPUT_HANDLE, nullptr);
  SetStdHandle(STD_OUTPUT_HANDLE, nullptr);
  SetStdHandle(STD_ERROR_HANDLE, nullptr);
  BOOL ok = CreateProcessW(nullptr, mutable_command.data(), nullptr, nullptr, FALSE,
      EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT, nullptr, nullptr,
      &startup.StartupInfo, &child);
  SetStdHandle(STD_INPUT_HANDLE, host_input);
  SetStdHandle(STD_OUTPUT_HANDLE, host_output);
  SetStdHandle(STD_ERROR_HANDLE, host_error);
  DeleteProcThreadAttributeList(attrs);
  CloseHandle(pty_input_read);
  CloseHandle(pty_output_write);
  if (!ok) { ClosePseudoConsole(console_handle); return 5; }
  child_process = child.hProcess;
  CloseHandle(child.hThread);
  HANDLE reader = CreateThread(nullptr, 0, RelayInput, nullptr, 0, nullptr);
  HANDLE closer = CreateThread(nullptr, 0, CloseConsoleWhenDone, nullptr, 0, nullptr);
  char buffer[8192];
  DWORD count, written;
  while (ReadFile(output_pipe, buffer, sizeof(buffer), &count, nullptr) && count) {
    DWORD offset = 0;
    while (offset < count && WriteFile(host_output, buffer + offset, count - offset, &written, nullptr) && written) offset += written;
  }
  WaitForSingleObject(closer, INFINITE);
  DWORD code = 0;
  GetExitCodeProcess(child_process, &code);
  CloseHandle(output_pipe);
  CloseHandle(child_process);
  CloseHandle(reader);
  CloseHandle(closer);
  return static_cast<int>(code);
}





