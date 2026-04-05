#pragma once

#include <cstdint>

void ResetRuntimeState();
void DisableRuntimeProcessing();
bool IsTrackedPlayerActor(uintptr_t actor, uint32_t actor_id);
void ObserveJustDistanceSample(int32_t tag, float distance_sq);
bool FinalizeJustResultOverride(int32_t tag, bool original_result, bool* candidate_flag);
void UpdateTrackedPlayerStatusComponent(uintptr_t actor, uint32_t actor_id, uintptr_t component);
