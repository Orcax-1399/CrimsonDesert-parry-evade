#include "config.h"
#include "config_watcher.h"
#include "hooks.h"
#include "logger.h"
#include "mod_logic.h"

#include <Windows.h>

#include <cwchar>
#include <filesystem>

namespace {

HMODULE g_module = nullptr;

std::wstring GetSiblingPath(const wchar_t* file_name) {
    std::wstring module_path(MAX_PATH, L'\0');
    const DWORD length = GetModuleFileNameW(g_module, module_path.data(), static_cast<DWORD>(module_path.size()));
    module_path.resize(length);

    auto path = std::filesystem::path(module_path);
    path.replace_filename(file_name);
    return path.wstring();
}

bool IsTargetProcess() {
    std::wstring process_path(MAX_PATH, L'\0');
    const DWORD length =
        GetModuleFileNameW(nullptr, process_path.data(), static_cast<DWORD>(process_path.size()));
    process_path.resize(length);
    if (process_path.empty()) {
        return false;
    }

    const auto file_name = std::filesystem::path(process_path).filename().wstring();
    return _wcsicmp(file_name.c_str(), L"CrimsonDesert.exe") == 0;
}

DWORD WINAPI InitializeMod(LPVOID) {
    if (!IsTargetProcess()) {
        return 0;
    }

    const auto config_path = GetSiblingPath(L"parry-evade.ini");
    const auto log_path = GetSiblingPath(L"parry-evade.log");
    const DWORD process_id = GetCurrentProcessId();

    if (!LoadConfig(config_path)) {
        InitializeLogger(log_path, true);
        Log("runtime: failed to load config (pid=%lu)", process_id);
        return 0;
    }

    const ModConfig config = GetConfig();
    InitializeLogger(log_path, config.general.log_enabled);

    Log("runtime: initialization started (pid=%lu)", process_id);
    Log("runtime: config path loaded");

    if (config.general.init_delay_ms > 0) {
        Sleep(config.general.init_delay_ms);
    }

    ResetRuntimeState();

    if (!InstallHooks()) {
        Log("runtime: installation failed (pid=%lu)", process_id);
        return 0;
    }

    if (!StartConfigWatcher()) {
        Log("runtime: config watcher unavailable (pid=%lu)", process_id);
    }

    Log("runtime: initialization finished (pid=%lu)", process_id);
    return 0;
}

}  // namespace

BOOL APIENTRY DllMain(HMODULE module, const DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_module = module;
        DisableThreadLibraryCalls(module);

        HANDLE thread = CreateThread(nullptr, 0, InitializeMod, nullptr, 0, nullptr);
        if (thread != nullptr) {
            CloseHandle(thread);
        }
    } else if (reason == DLL_PROCESS_DETACH) {
        StopConfigWatcher();
        RemoveHooks();
        ShutdownLogger();
    }

    return TRUE;
}
