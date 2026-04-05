#pragma once

#include <Windows.h>

#include <string>

struct JustAssistConfig {
    bool enabled = true;
    double range = 2.5;

    bool operator==(const JustAssistConfig&) const = default;
};

struct GeneralConfig {
    bool enabled = true;
    bool log_enabled = true;
    DWORD init_delay_ms = 0;
    DWORD stale_component_ms = 60000;
    DWORD relock_idle_ms = 10000;

    bool operator==(const GeneralConfig&) const = default;
};

struct ModConfig {
    GeneralConfig general;
    JustAssistConfig guard_assist;
    JustAssistConfig evade_assist;

    bool operator==(const ModConfig&) const = default;
};

bool LoadConfig(const std::wstring& config_path);
bool ReadConfigSnapshot(const std::wstring& config_path, ModConfig* config);
void SetConfigSnapshot(const std::wstring& config_path, const ModConfig& config);
ModConfig GetConfig();
std::wstring GetLoadedConfigPath();
