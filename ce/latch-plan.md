# CE latch test plan

This folder contains two first-pass Auto Assemble scripts.

It also contains three verification scripts that should now be tested first.

## 1. just_guard_latch.aa

- Hook:
  - `CrimsonDesert.exe+BACF250`
  - `sub_14BACF250`
- Goal:
  - Keep the guard allow comparator open for a short time after it starts being evaluated.
- Default window:
  - `250 ms`
- Editable symbol:
  - `just_guard_latch_window_ms`

## 2. just_evade_latch_probe.aa

- Hook:
  - `CrimsonDesert.exe+1091610`
  - `sub_141091610`
- Goal:
  - Keep the evade spatial probe in a short forced-success state after probe evaluation starts.
- Default window:
  - `180 ms`
- Editable symbol:
  - `just_evade_latch_window_ms`
- Note:
  - This one is experimental.
  - If it feels inverted, flip the script return from `mov al,01` to `xor al,al`.

## Test order

1. Test `verify_guard_14BACF250.aa` first.
2. Test `verify_evade_141091610.aa` second.
3. Test `verify_evade_1479A2B90.aa` third.
4. For each verification script:
   set `db 1`, test a few minutes.
5. Then change the same script to:
   `db 0`, test again.
6. Only after that return to the latch scripts.

## Verification scripts

### verify_guard_14BACF250.aa

- Hook:
  - `CrimsonDesert.exe+BACF250`
- Symbol:
  - `guard_verify_mode`
- Meaning:
  - `db 1` = always allow
  - `db 0` = always deny

### verify_evade_141091610.aa

- Hook:
  - `CrimsonDesert.exe+1091610`
- Symbol:
  - `evade_610_verify_mode`
- Meaning:
  - `db 1` = always allow
  - `db 0` = always deny

### verify_evade_1479A2B90.aa

- Hook:
  - `CrimsonDesert.exe+79A2B90`
- Symbol:
  - `evade_2b90_verify_mode`
- Meaning:
  - `db 1` = always allow
  - `db 0` = always deny

## What to observe

- Guard:
  - when `guard_verify_mode = 1`, does JustGuard become obviously easier
  - when `guard_verify_mode = 0`, does JustGuard almost disappear
  - easier JustGuard
  - easier CounterAttack follow-up
  - whether NPC hard-stun becomes too sticky

- Evade:
  - when `evade_610_verify_mode = 1`, does JustEvade become obviously easier
  - when `evade_610_verify_mode = 0`, does JustEvade almost disappear
  - same questions again for `evade_2b90_verify_mode`
  - easier JustEvade timing
  - whether self-only VFX triggers reliably
  - whether behavior becomes inverted / no-op

## If guard works but is too strong

- Lower `just_guard_latch_window_ms`
- Next iteration should move from entry latch to a stop-on-success latch

## If evade is inverted

- Change:
  - `mov al,01`
- To:
  - `xor al,al`

That will flip the forced return value for the probe helper.
