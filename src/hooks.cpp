#include "hooks.h"

#include "logger.h"
#include "mod_logic.h"
#include "scanner.h"

#include <cstdint>
#include <mutex>
#include <utility>

#include <safetyhook.hpp>

namespace {

constexpr int32_t kJustGuardTag = 31;
constexpr int32_t kJustEvadeTag = 32;

std::mutex g_hook_mutex;
SafetyHookInline g_just_core_hook{};

bool SAFETYHOOK_FASTCALL HookedJustCore(__int64 a1, float* a2, float a3, char a4, bool* a5) {
    const bool original_result = g_just_core_hook.fastcall<bool>(a1, a2, a3, a4, a5);
    const int32_t tag = a4 != 0 ? kJustGuardTag : kJustEvadeTag;
    return FinalizeJustResultOverride(tag, original_result, a5);
}

void ResetAllHooksUnlocked() {
    if (g_just_core_hook) {
        g_just_core_hook.reset();
    }
}

bool InstallJustCoreHook() {
    const uintptr_t target = ScanForJustCoreFunction();
    if (target == 0) {
        return false;
    }

    g_just_core_hook =
        safetyhook::create_inline(reinterpret_cast<void*>(target), reinterpret_cast<void*>(HookedJustCore));
    if (!g_just_core_hook) {
        Log("runtime: failed to initialize one required path");
        return false;
    }

    return true;
}

}  // namespace

bool InstallHooks() {
    std::lock_guard lock(g_hook_mutex);
    if (g_just_core_hook) {
        return true;
    }

    if (!InstallJustCoreHook()) {
        ResetAllHooksUnlocked();
        Log("runtime: just core hook unavailable");
        return false;
    }

    return true;
}

void RemoveHooks() {
    std::lock_guard lock(g_hook_mutex);
    ResetAllHooksUnlocked();
}
