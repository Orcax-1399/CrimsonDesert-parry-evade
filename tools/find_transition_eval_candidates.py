#!/usr/bin/env python3
"""
Bulk-scan a Crimson Desert memory dump for transition/allow-evaluator call sites.

Goal:
- avoid manually browsing hundreds of MB of assembly
- find code shaped like:
    mov rcx, rbx
    call <evaluator>
    test al, al
    jz/jnz ...

Primary inspiration comes from the external CDGuardCancel research, but this script
is intentionally heuristic rather than tied to one exact RVA.

Typical usage:
    py -3 tools/find_transition_eval_candidates.py ^
        --dump "E:\\SteamLibrary\\steamapps\\common\\Crimson Desert\\bin64\\CrimsonDesert_dump.bin" ^
        --map  "E:\\SteamLibrary\\steamapps\\common\\Crimson Desert\\bin64\\CrimsonDesert_dump.map"

Optional:
    --limit 200
    --strict-only
"""

from __future__ import annotations

import argparse
import struct
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, List, Optional, Sequence, Tuple

import capstone


IMAGE_BASE = 0x140000000


@dataclass(frozen=True)
class Section:
    file_off: int
    va: int
    size: int
    protect: int
    kind: str


@dataclass
class Candidate:
    score: int
    site_va: int
    target_va: int
    pattern: str
    file_off: int
    context: List[str]


def parse_map(map_path: Path) -> List[Section]:
    sections: List[Section] = []
    with map_path.open("r", encoding="utf-8", errors="replace") as handle:
        for raw_line in handle:
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            parts = [part.strip() for part in line.split("|")]
            if len(parts) < 5:
                continue
            try:
                sections.append(
                    Section(
                        file_off=int(parts[0], 16),
                        va=int(parts[1], 16),
                        size=int(parts[2], 16),
                        protect=int(parts[3], 16),
                        kind=parts[4],
                    )
                )
            except ValueError:
                continue
    return sections


def file_off_to_va(file_off: int, sections: Sequence[Section]) -> Optional[int]:
    for section in sections:
        if section.file_off <= file_off < section.file_off + section.size:
            return section.va + (file_off - section.file_off)
    return None


def va_to_file_off(va: int, sections: Sequence[Section]) -> Optional[int]:
    for section in sections:
        if section.va <= va < section.va + section.size:
            return section.file_off + (va - section.va)
    return None


def compile_pattern(spec: str) -> Tuple[bytes, List[bool]]:
    tokens = spec.split()
    pattern = bytearray()
    mask: List[bool] = []
    for token in tokens:
        if token == "??":
            pattern.append(0)
            mask.append(False)
        else:
            pattern.append(int(token, 16))
            mask.append(True)
    return bytes(pattern), mask


def masked_find_all(blob: bytes, pattern: bytes, mask: Sequence[bool]) -> Iterable[int]:
    plen = len(pattern)
    limit = len(blob) - plen + 1
    for start in range(max(0, limit)):
        for idx in range(plen):
            if mask[idx] and blob[start + idx] != pattern[idx]:
                break
        else:
            yield start


def disassemble_window(
    dump: bytes,
    sections: Sequence[Section],
    center_va: int,
    before_bytes: int = 24,
    after_bytes: int = 32,
) -> List[str]:
    start_va = max(IMAGE_BASE, center_va - before_bytes)
    start_off = va_to_file_off(start_va, sections)
    end_off = va_to_file_off(center_va + after_bytes, sections)
    if start_off is None or end_off is None or end_off <= start_off:
        return []

    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
    md.detail = False
    data = dump[start_off : end_off + 16]
    lines: List[str] = []
    for insn in md.disasm(data, start_va):
        marker = " <<<" if insn.address == center_va else ""
        lines.append(f"{insn.address:016X}  {insn.mnemonic:8s} {insn.op_str}{marker}")
        if insn.address > center_va + after_bytes:
            break
    return lines


def score_context(context: Sequence[str], strict_name: str) -> int:
    score = 0
    if strict_name == "strict":
        score += 5
    elif strict_name == "medium":
        score += 3
    else:
        score += 1

    joined = "\n".join(context).lower()
    if "mov      rcx, rbx" in joined or "mov rcx, rbx" in joined:
        score += 2
    if "test     al, al" in joined or "test al, al" in joined:
        score += 2
    if " je " in joined or " jne " in joined or "jz " in joined or "jnz " in joined:
        score += 1
    if "[rbx + 0x48]" in joined or "[rbx+0x48]" in joined:
        score += 1
    if "[rbx + 0x40]" in joined or "[rbx+0x40]" in joined:
        score += 1
    return score


def collect_candidates(
    dump: bytes,
    sections: Sequence[Section],
    strict_only: bool,
) -> List[Candidate]:
    code_sections = [section for section in sections if section.kind.upper() == "CODE"]
    patterns = [
        (
            "strict",
            "0F 28 CE 48 89 4C 24 20 48 8B CB E8 ?? ?? ?? ?? 84 C0",
            11,
        ),
        (
            "medium",
            "48 8B CB E8 ?? ?? ?? ?? 84 C0",
            3,
        ),
        (
            "broad",
            "48 8B CB E8 ?? ?? ?? ??",
            3,
        ),
    ]

    if strict_only:
        patterns = patterns[:1]

    out: List[Candidate] = []
    seen_sites: set[int] = set()

    for name, spec, call_off in patterns:
        pattern, mask = compile_pattern(spec)
        for section in code_sections:
            blob = dump[section.file_off : section.file_off + section.size]
            for rel_off in masked_find_all(blob, pattern, mask):
                site_va = section.va + rel_off + call_off
                if site_va in seen_sites:
                    continue

                call_file_off = section.file_off + rel_off + call_off
                call_bytes = dump[call_file_off : call_file_off + 5]
                if len(call_bytes) < 5 or call_bytes[0] != 0xE8:
                    continue

                disp = struct.unpack_from("<i", call_bytes, 1)[0]
                target_va = site_va + 5 + disp
                context = disassemble_window(dump, sections, site_va)
                score = score_context(context, name)

                if name == "broad":
                    # Broad hits must still show test al,al in the local window.
                    joined = "\n".join(context).lower()
                    if "test     al, al" not in joined and "test al, al" not in joined:
                        continue

                out.append(
                    Candidate(
                        score=score,
                        site_va=site_va,
                        target_va=target_va,
                        pattern=name,
                        file_off=call_file_off,
                        context=context,
                    )
                )
                seen_sites.add(site_va)
    return sorted(out, key=lambda item: (-item.score, item.site_va))


def main() -> int:
    parser = argparse.ArgumentParser(description="Find transition/allow-evaluator candidates from a memory dump.")
    parser.add_argument("--dump", required=True, help="Path to CrimsonDesert_dump.bin")
    parser.add_argument("--map", required=True, help="Path to CrimsonDesert_dump.map")
    parser.add_argument("--limit", type=int, default=120, help="How many candidates to print")
    parser.add_argument("--strict-only", action="store_true", help="Only use the strict AOB pattern")
    args = parser.parse_args()

    dump_path = Path(args.dump)
    map_path = Path(args.map)
    if not dump_path.is_file():
        raise SystemExit(f"dump not found: {dump_path}")
    if not map_path.is_file():
        raise SystemExit(f"map not found: {map_path}")

    sections = parse_map(map_path)
    dump = dump_path.read_bytes()

    candidates = collect_candidates(dump, sections, args.strict_only)
    print(f"[*] candidates: {len(candidates)}")
    print(f"[*] showing top {min(args.limit, len(candidates))}")
    print()

    for idx, cand in enumerate(candidates[: args.limit], start=1):
        print(f"[{idx}] score={cand.score} pattern={cand.pattern}")
        print(f"    site   = 0x{cand.site_va:X}")
        print(f"    target = 0x{cand.target_va:X}")
        print(f"    file   = 0x{cand.file_off:X}")
        for line in cand.context:
            print(f"    {line}")
        print()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
