# Current Just Core

This document describes the current mainline runtime in `parry-evade`.

It only reflects the active shipping branch.

Experimental upstream candidate/timing analysis is no longer part of this branch and should be moved to a separate branch.

## Current Runtime Scope

The project currently keeps only:

- player source capture
- just core inline override
- final distance sample capture
- INI hot reload

There is no active timing-window expansion in this branch.

## Current Mainline Policy

The current branch intentionally returns to the earlier broad-assist model.

The rule is:

- keep original success
- if original failed, still allow assist by default
- only use distance as the active restriction when a valid upstream distance sample exists

In practical terms:

```text
final_allow =
    original_allow
    or no_distance_sample
    or distance_sq <= Range^2
```

This means timing/candidate formation is not used as an active gate in the main branch.

## Why This Rollback Exists

The newer prototype tried to depend on upstream candidate formation:

- overlap capture
- timing-derived promotion
- final distance gating

That model turned out to be too constrained for the main branch because many desired early assists never formed a valid upstream candidate.

As a result, even large timing settings still felt close to vanilla difficulty.

The mainline branch therefore rolls back to the broader assist model and keeps only a distance limit so the result stays at least partially controllable.

## Upstream Reference Function

The upstream function still used as the control point is:

```cpp
bool __fastcall sub_1406A1D50(__int64 a1, float *a2, float a3, char a4, bool *a5);
```

Confirmed semantics:

- `a4 = 1` means guard
- `a4 = 0` means evade
- the final native distance compare is still near `0x1406A209F`
- previous pre-update control point was `sub_140678D80`

## Active Hooks

The current branch installs:

- player pointer/status capture
- inline hook on `sub_1406A1D50`
- mid-hook on the final distance compare

The branch does not install the old overlap/timing capture hook anymore.

## User-Facing Config

The active user-facing settings are now:

- `GuardAssist.Enabled`
- `GuardAssist.Range`
- `EvadeAssist.Enabled`
- `EvadeAssist.Range`

The old timing window parameters are intentionally removed from the active INI in this branch.

## Logging

Runtime logging still exists.

Current useful fields are:

- `original`
- `distance_valid`
- `distance`
- `distance_sq`
- `range`
- `final`

Interpretation:

- `distance_valid=0` means this call never produced a sampled final distance value
- in that case the current branch keeps the broad allow behavior
- `distance_valid=1` means the branch can enforce `Range`

## Branching Guidance

If more upstream work is needed, do it in a separate experimental branch.

That branch can continue to explore:

- upstream candidate creation
- no-candidate return takeover
- earlier guard/evade event filters

But the mainline branch should stay simple:

- broad assist
- distance-only active restriction
- minimal moving parts
