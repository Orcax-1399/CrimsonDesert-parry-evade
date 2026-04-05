#include "mod_logic.h"

#include "config.h"
#include "logger.h"

#include <Windows.h>

#include <atomic>
#include <cmath>
#include <cstdint>
#include <mutex>

namespace {

constexpr int32_t kJustGuardTag = 31;
constexpr int32_t kJustEvadeTag = 32;
constexpr uintptr_t kMinimumPointerAddress = 0x10000000;

std::mutex g_state_mutex;
std::atomic<uintptr_t> g_player_actor{0};
std::atomic<uint32_t> g_player_actor_id{0};
std::atomic<uintptr_t> g_player_status_component{0};
std::atomic<bool> g_runtime_enabled{true};
std::atomic<std::uint32_t> g_distance_log_count{0};
std::atomic<std::uint32_t> g_promote_log_count{0};
std::atomic<std::uint32_t> g_reject_log_count{0};

struct JustAssistContext {
    bool distance_valid = false;
    float distance_sq = 0.0f;
};

thread_local JustAssistContext g_guard_context{};
thread_local JustAssistContext g_evade_context{};

JustAssistContext* SelectJustAssistContext(const int32_t tag) {
    switch (tag) {
    case kJustGuardTag:
        return &g_guard_context;
    case kJustEvadeTag:
        return &g_evade_context;
    default:
        return nullptr;
    }
}

const JustAssistConfig* SelectJustAssistConfig(const ModConfig& config, const int32_t tag) {
    switch (tag) {
    case kJustGuardTag:
        return &config.guard_assist;
    case kJustEvadeTag:
        return &config.evade_assist;
    default:
        return nullptr;
    }
}

const char* TagName(const int32_t tag) {
    switch (tag) {
    case kJustGuardTag:
        return "guard";
    case kJustEvadeTag:
        return "evade";
    default:
        return "unknown";
    }
}

bool ShouldEmitRuntimeLog(std::atomic<std::uint32_t>& counter) {
    const auto current = counter.fetch_add(1, std::memory_order_acq_rel);
    return current < 200;
}

}  // namespace

void ResetRuntimeState() {
    std::lock_guard lock(g_state_mutex);
    g_player_actor.store(0, std::memory_order_release);
    g_player_actor_id.store(0, std::memory_order_release);
    g_player_status_component.store(0, std::memory_order_release);
    g_runtime_enabled.store(true, std::memory_order_release);
    g_distance_log_count.store(0, std::memory_order_release);
    g_promote_log_count.store(0, std::memory_order_release);
    g_reject_log_count.store(0, std::memory_order_release);
    g_guard_context = {};
    g_evade_context = {};
}

void DisableRuntimeProcessing() {
    g_runtime_enabled.store(false, std::memory_order_release);
}

bool IsTrackedPlayerActor(const uintptr_t actor, const uint32_t actor_id) {
    const auto tracked_actor = g_player_actor.load(std::memory_order_acquire);
    if (tracked_actor >= kMinimumPointerAddress && actor >= kMinimumPointerAddress && tracked_actor == actor) {
        return true;
    }

    const auto tracked_actor_id = g_player_actor_id.load(std::memory_order_acquire);
    return tracked_actor_id != 0 && actor_id != 0 && tracked_actor_id == actor_id;
}

void ObserveJustDistanceSample(const int32_t tag, const float distance_sq) {
    auto* const context = SelectJustAssistContext(tag);
    if (context == nullptr || !std::isfinite(distance_sq) || distance_sq < 0.0f) {
        return;
    }

    context->distance_valid = true;
    context->distance_sq = distance_sq;

    if (ShouldEmitRuntimeLog(g_distance_log_count)) {
        Log("just-runtime: tag=%s distance_sq=%.4f", TagName(tag), distance_sq);
    }
}

bool FinalizeJustResultOverride(const int32_t tag, const bool original_result, bool* const candidate_flag) {
    auto* const context = SelectJustAssistContext(tag);
    const auto config = GetConfig();
    const auto* const assist_config = SelectJustAssistConfig(config, tag);
    if (context == nullptr || !g_runtime_enabled.load(std::memory_order_acquire) || !config.general.enabled ||
        assist_config == nullptr || !assist_config->enabled) {
        if (context != nullptr) {
            *context = {};
        }
        return original_result;
    }

    const bool distance_allow =
        context->distance_valid && static_cast<double>(context->distance_sq) <= (assist_config->range * assist_config->range);
    const bool forced_allow = !context->distance_valid || distance_allow;
    const bool final_result = original_result || forced_allow;

    if (candidate_flag != nullptr && final_result) {
        *candidate_flag = true;
    }

    if (ShouldEmitRuntimeLog(final_result && !original_result ? g_promote_log_count : g_reject_log_count)) {
        Log(
            "just-runtime: tag=%s final=%s original=%d distance_valid=%d distance=%d distance_sq=%.4f range=%.4f",
            TagName(tag),
            final_result ? "allow" : "reject",
            original_result ? 1 : 0,
            context->distance_valid ? 1 : 0,
            distance_allow ? 1 : 0,
            context->distance_valid ? context->distance_sq : -1.0f,
            assist_config->range);
    }

    *context = {};
    return final_result;
}

void UpdateTrackedPlayerStatusComponent(const uintptr_t actor, const uint32_t actor_id, const uintptr_t component) {
    if (component < kMinimumPointerAddress) {
        return;
    }

    const auto current_component = g_player_status_component.load(std::memory_order_acquire);
    const auto current_actor = g_player_actor.load(std::memory_order_acquire);
    const auto current_actor_id = g_player_actor_id.load(std::memory_order_acquire);
    if (current_component == component && current_actor == actor && current_actor_id == actor_id) {
        return;
    }

    std::lock_guard lock(g_state_mutex);
    g_player_actor.store(actor, std::memory_order_release);
    g_player_actor_id.store(actor_id, std::memory_order_release);
    g_player_status_component.store(component, std::memory_order_release);
}
