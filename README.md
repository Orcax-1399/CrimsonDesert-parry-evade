# parry-evade

`parry-evade` is a private ASI scaffold for `Crimson Desert`.

This directory was forked from the existing native x64 ASI skeleton so future work can stay isolated from the public shared line.

## Build

Requirements:

- Visual Studio 2022
- CMake

Build example:

```bash
cmake -S . -B build -G "Visual Studio 17 2022" -A x64
cmake --build build --config Release
```

Output:

- `build/Release/parry-evade.asi`

Runtime files:

- `parry-evade.log`

## Logging Policy

This project intentionally keeps runtime logs high-level and does not use an external runtime config file.

- Do not expose hook point names in logs
- Do not expose hook addresses or scan anchors in logs
- Put implementation details in local documentation instead

Current implementation notes live in:

- `implementation-notes.md`
