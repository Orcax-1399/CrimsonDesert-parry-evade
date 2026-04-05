#include "config.h"

#include <atomic>
#include <cmath>
#include <cwchar>
#include <memory>
#include <mutex>

namespace {

std::atomic<std::shared_ptr<const ModConfig>> g_config{std::make_shared<const ModConfig>(ModConfig{})};
std::mutex g_config_path_mutex;
std::wstring g_config_path;

bool ReadBool(const wchar_t* section, const wchar_t* key, const bool default_value, const std::wstring& path) {
    return GetPrivateProfileIntW(section, key, default_value ? 1 : 0, path.c_str()) != 0;
}

DWORD ReadDword(const wchar_t* section, const wchar_t* key, const DWORD default_value, const std::wstring& path) {
    return static_cast<DWORD>(GetPrivateProfileIntW(section, key, static_cast<int>(default_value), path.c_str()));
}

double ReadDoubleRaw(const wchar_t* section, const wchar_t* key, const double default_value, const std::wstring& path) {
    wchar_t buffer[64]{};
    const auto default_text = std::to_wstring(default_value);
    GetPrivateProfileStringW(
        section, key, default_text.c_str(), buffer, static_cast<DWORD>(sizeof(buffer) / sizeof(buffer[0])), path.c_str());

    wchar_t* end = nullptr;
    const double parsed = std::wcstod(buffer, &end);
    if (end == buffer || !std::isfinite(parsed)) {
        return default_value;
    }

    return parsed;
}

double ReadNonNegativeDouble(const wchar_t* section, const wchar_t* key, const double default_value, const std::wstring& path) {
    const double parsed = ReadDoubleRaw(section, key, default_value, path);
    if (parsed < 0.0) {
        return default_value;
    }

    return parsed;
}

double ClampDouble(const double value, const double minimum, const double maximum, const double fallback) {
    if (!std::isfinite(value)) {
        return fallback;
    }

    if (value < minimum) {
        return minimum;
    }

    if (value > maximum) {
        return maximum;
    }

    return value;
}

void SanitizeJustAssistConfig(JustAssistConfig* const config) {
    if (config == nullptr) {
        return;
    }

    config->range = ClampDouble(config->range, 0.0, 1000.0, 2.5);
}

void SanitizeConfig(ModConfig* const next) {
    if (next == nullptr) {
        return;
    }

    if (next->general.stale_component_ms == 0) {
        next->general.stale_component_ms = 60000;
    }

    if (next->general.relock_idle_ms == 0) {
        next->general.relock_idle_ms = 10000;
    }

    SanitizeJustAssistConfig(&next->guard_assist);
    SanitizeJustAssistConfig(&next->evade_assist);
}

}  // namespace

bool ReadConfigSnapshot(const std::wstring& config_path, ModConfig* const config) {
    if (config == nullptr) {
        return false;
    }

    ModConfig next{};

    next.general.enabled = ReadBool(L"General", L"Enabled", next.general.enabled, config_path);
    next.general.log_enabled = ReadBool(L"General", L"LogEnabled", next.general.log_enabled, config_path);
    next.general.init_delay_ms = ReadDword(L"General", L"InitDelayMs", next.general.init_delay_ms, config_path);
    next.general.stale_component_ms =
        ReadDword(L"General", L"StaleComponentMs", next.general.stale_component_ms, config_path);
    next.general.relock_idle_ms = ReadDword(L"General", L"RelockIdleMs", next.general.relock_idle_ms, config_path);

    next.guard_assist.enabled = ReadBool(L"GuardAssist", L"Enabled", next.guard_assist.enabled, config_path);
    next.guard_assist.range =
        ReadNonNegativeDouble(L"GuardAssist", L"Range", next.guard_assist.range, config_path);

    next.evade_assist.enabled = ReadBool(L"EvadeAssist", L"Enabled", next.evade_assist.enabled, config_path);
    next.evade_assist.range =
        ReadNonNegativeDouble(L"EvadeAssist", L"Range", next.evade_assist.range, config_path);

    SanitizeConfig(&next);
    *config = next;
    return true;
}

void SetConfigSnapshot(const std::wstring& config_path, const ModConfig& config) {
    g_config.store(std::make_shared<const ModConfig>(config), std::memory_order_release);

    std::lock_guard lock(g_config_path_mutex);
    g_config_path = config_path;
}

bool LoadConfig(const std::wstring& config_path) {
    ModConfig next{};
    if (!ReadConfigSnapshot(config_path, &next)) {
        return false;
    }

    SetConfigSnapshot(config_path, next);
    return true;
}

ModConfig GetConfig() {
    const auto snapshot = g_config.load(std::memory_order_acquire);
    if (!snapshot) {
        return {};
    }

    return *snapshot;
}

std::wstring GetLoadedConfigPath() {
    std::lock_guard lock(g_config_path_mutex);
    return g_config_path;
}
