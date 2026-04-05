#pragma once

#include <cstdint>

struct PlayerPointerCaptureTarget {
    uintptr_t address = 0;
};

uintptr_t ScanForDamageSlotAccess();
uintptr_t ScanForDamageValueAccess();
uintptr_t ScanForAbyssDurabilityDeltaAccess();
uintptr_t ScanForDurabilityDeltaAccess();
uintptr_t ScanForDurabilityWriteAccess();
uintptr_t ScanForItemGainAccess();
uintptr_t ScanForJustCoreFunction();
uintptr_t ScanForJustDistanceFinalCompareAccess();
PlayerPointerCaptureTarget ScanForPlayerPointerCapture();
