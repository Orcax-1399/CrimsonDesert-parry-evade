#include "hooks.h"

#include "logger.h"
#include "mod_logic.h"
#include "scanner.h"

#include <Windows.h>

#include <cstdint>
#include <mutex>
#include <utility>

#include <safetyhook.hpp>

namespace {

constexpr uintptr_t kMinimumPointerAddress = 0x10000000;
constexpr int32_t kJustGuardTag = 31;
constexpr int32_t kJustEvadeTag = 32;

std::mutex g_hook_mutex;
SafetyHookMid g_player_pointer_hook{};
SafetyHookMid g_just_distance_hook{};
SafetyHookInline g_just_core_hook{};

uintptr_t LoadActorFromJustResult(const uintptr_t result_object) {
    if (result_object < kMinimumPointerAddress) {
        return 0;
    }

    __try {
        const uintptr_t actor = *reinterpret_cast<const uintptr_t*>(result_object + 0x08);
        return actor >= kMinimumPointerAddress ? actor : 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return 0;
    }
}

uint32_t LoadActorId(const uintptr_t actor) {
    if (actor < kMinimumPointerAddress) {
        return 0;
    }

    __try {
        return *reinterpret_cast<const uint32_t*>(actor + 0x60);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return 0;
    }
}

void PlayerPointerCallback(SafetyHookContext& ctx) {
    const uintptr_t capture_base = ctx.rax;
    if (capture_base < kMinimumPointerAddress) {
        return;
    }

    __try {
        const uintptr_t component = *reinterpret_cast<const uintptr_t*>(capture_base + 0x20);
        const uintptr_t actor_container = *reinterpret_cast<const uintptr_t*>(capture_base + 0x40);
        const uintptr_t actor = actor_container >= kMinimumPointerAddress
            ? *reinterpret_cast<const uintptr_t*>(actor_container + 0x08)
            : 0;
        const uint32_t actor_id = actor >= kMinimumPointerAddress
            ? *reinterpret_cast<const uint32_t*>(actor + 0x60)
            : 0;

        if (component < kMinimumPointerAddress) {
            return;
        }

        UpdateTrackedPlayerStatusComponent(actor, actor_id, component);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
    }
}

bool SAFETYHOOK_FASTCALL HookedJustCore(__int64 a1, float* a2, float a3, char a4, bool* a5) {
    const bool original_result = g_just_core_hook.fastcall<bool>(a1, a2, a3, a4, a5);
    const int32_t tag = a4 != 0 ? kJustGuardTag : kJustEvadeTag;
    return FinalizeJustResultOverride(tag, original_result, a5);
}

void JustDistanceCallback(SafetyHookContext& ctx) {
    const int32_t tag = static_cast<int32_t>(ctx.rbx & 0xFFu) != 0 ? kJustGuardTag : kJustEvadeTag;
    ObserveJustDistanceSample(tag, ctx.xmm0.f32[0]);
}

void ResetAllHooksUnlocked() {
    if (g_just_distance_hook) {
        g_just_distance_hook.reset();
    }

    if (g_just_core_hook) {
        g_just_core_hook.reset();
    }

    if (g_player_pointer_hook) {
        g_player_pointer_hook.reset();
    }
}

bool InstallPlayerPointerHook() {
    const auto target = ScanForPlayerPointerCapture();
    if (target.address == 0) {
        return false;
    }

    auto hook_result = SafetyHookMid::create(reinterpret_cast<void*>(target.address), PlayerPointerCallback);
    if (!hook_result.has_value()) {
        Log("runtime: failed to initialize one required path");
        return false;
    }

    g_player_pointer_hook = std::move(*hook_result);
    return true;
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

bool InstallJustDistanceHook() {
    const uintptr_t target = ScanForJustDistanceFinalCompareAccess();
    if (target == 0) {
        return false;
    }

    auto hook_result = SafetyHookMid::create(reinterpret_cast<void*>(target), JustDistanceCallback);
    if (!hook_result.has_value()) {
        Log("runtime: failed to initialize one required path");
        return false;
    }

    g_just_distance_hook = std::move(*hook_result);
    return true;
}

}  // namespace

bool InstallHooks() {
    std::lock_guard lock(g_hook_mutex);
    if (g_player_pointer_hook && g_just_distance_hook && g_just_core_hook) {
        return true;
    }

    if (!InstallPlayerPointerHook()) {
        Log("runtime: player source path unavailable");
        return false;
    }

    if (!InstallJustCoreHook()) {
        ResetAllHooksUnlocked();
        Log("runtime: just core hook unavailable");
        return false;
    }

    if (!InstallJustDistanceHook()) {
        ResetAllHooksUnlocked();
        Log("runtime: distance capture path unavailable");
        return false;
    }

    return true;
}

void RemoveHooks() {
    std::lock_guard lock(g_hook_mutex);
    ResetAllHooksUnlocked();
}
