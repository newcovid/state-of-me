#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  bool start_hidden = false;
  for (const auto& arg : command_line_arguments) {
    if (arg == "--silent" || arg == "--minimized" || arg == "--tray") {
      start_hidden = true;
      break;
    }
  }

  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, TRUE, L"Local\\StateOfMe.Desktop");
  if (instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (!start_hidden) {
      HANDLE wake_event =
          ::OpenEventW(EVENT_MODIFY_STATE, FALSE, L"Local\\StateOfMe.Show");
      if (wake_event != nullptr) {
        ::SetEvent(wake_event);
        ::CloseHandle(wake_event);
      }
    }
    ::CloseHandle(instance_mutex);
    return EXIT_SUCCESS;
  }

  HANDLE wake_event =
      ::CreateEventW(nullptr, FALSE, FALSE, L"Local\\StateOfMe.Show");

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, wake_event, start_hidden);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1180, 760);
  if (!window.Create(L"State of Me", origin, size)) {
    if (wake_event != nullptr) {
      ::CloseHandle(wake_event);
    }
    if (instance_mutex != nullptr) {
      ::CloseHandle(instance_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (wake_event != nullptr) {
    ::CloseHandle(wake_event);
  }
  if (instance_mutex != nullptr) {
    ::ReleaseMutex(instance_mutex);
    ::CloseHandle(instance_mutex);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
