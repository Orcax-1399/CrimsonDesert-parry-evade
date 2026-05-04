#include "scanner.h"

#include "logger.h"

#include <Windows.h>

#include <cstdint>
#include <cstddef>
#include <cstring>
#include <string>
#include <vector>

namespace {

struct PatternDefinition {
    const char* name = nullptr;
    const char* text = nullptr;
    std::ptrdiff_t hook_offset = 0;
};

struct SectionSpan {
    const std::uint8_t* begin = nullptr;
    std::size_t size = 0;
    std::string section_name;
    bool executable = false;
};

struct PatternByte {
    std::uint8_t value = 0;
    bool wildcard = false;
};

struct MatchResult {
    uintptr_t address = 0;
    std::string section_name;
};

enum class ScanStatus {
    NotFound,
    Unique,
    Ambiguous,
};

struct ScanOutcome {
    uintptr_t address = 0;
    ScanStatus status = ScanStatus::NotFound;
};

SectionSpan EnumerateMainModuleImageSpan() {
    const auto module = reinterpret_cast<const std::uint8_t*>(GetModuleHandleW(nullptr));
    if (module == nullptr) {
        Log("scanner: failed to inspect main module");
        return {};
    }

    const auto dos_header = reinterpret_cast<const IMAGE_DOS_HEADER*>(module);
    if (dos_header->e_magic != IMAGE_DOS_SIGNATURE) {
        Log("scanner: invalid module header");
        return {};
    }

    const auto nt_headers = reinterpret_cast<const IMAGE_NT_HEADERS64*>(module + dos_header->e_lfanew);
    if (nt_headers->Signature != IMAGE_NT_SIGNATURE) {
        Log("scanner: invalid module header");
        return {};
    }

    const auto image_size = static_cast<std::size_t>(nt_headers->OptionalHeader.SizeOfImage);
    if (image_size == 0) {
        Log("scanner: invalid module image span");
        return {};
    }

    return {
        module,
        image_size,
        "[image]",
        true,
    };
}

std::vector<SectionSpan> EnumerateMainModuleSections(const bool text_only) {
    std::vector<SectionSpan> sections;

    const auto module = reinterpret_cast<const std::uint8_t*>(GetModuleHandleW(nullptr));
    if (module == nullptr) {
        Log("scanner: failed to inspect main module");
        return sections;
    }

    const auto dos_header = reinterpret_cast<const IMAGE_DOS_HEADER*>(module);
    if (dos_header->e_magic != IMAGE_DOS_SIGNATURE) {
        Log("scanner: invalid module header");
        return sections;
    }

    const auto nt_headers = reinterpret_cast<const IMAGE_NT_HEADERS64*>(module + dos_header->e_lfanew);
    if (nt_headers->Signature != IMAGE_NT_SIGNATURE) {
        Log("scanner: invalid module header");
        return sections;
    }

    const auto first_section = IMAGE_FIRST_SECTION(nt_headers);
    for (unsigned i = 0; i < nt_headers->FileHeader.NumberOfSections; ++i) {
        const auto& section = first_section[i];

        char name_buffer[9]{};
        std::memcpy(name_buffer, section.Name, 8);
        const std::string section_name(name_buffer);

        if (text_only && section_name != ".text") {
            continue;
        }

        if (section.Misc.VirtualSize == 0) {
            continue;
        }

        sections.push_back({
            module + section.VirtualAddress,
            static_cast<std::size_t>(section.Misc.VirtualSize),
            section_name,
            (section.Characteristics & IMAGE_SCN_MEM_EXECUTE) != 0,
        });
    }

    return sections;
}

std::vector<PatternByte> ParsePattern(const char* text) {
    std::vector<PatternByte> bytes;
    std::string token;

    for (const char* cursor = text; *cursor != '\0';) {
        while (*cursor == ' ') {
            ++cursor;
        }

        if (*cursor == '\0') {
            break;
        }

        const char* token_start = cursor;
        while (*cursor != '\0' && *cursor != ' ') {
            ++cursor;
        }

        token.assign(token_start, cursor);
        if (token == "?" || token == "??" || token == "*") {
            bytes.push_back({0, true});
        } else {
            bytes.push_back({static_cast<std::uint8_t>(std::stoul(token, nullptr, 16)), false});
        }
    }

    return bytes;
}

std::vector<MatchResult> ScanPattern(const std::vector<SectionSpan>& spans,
                                     const std::vector<PatternByte>& pattern,
                                     const std::size_t max_results) {
    std::vector<MatchResult> results;
    if (pattern.empty()) {
        return results;
    }

    for (const auto& span : spans) {
        if (span.begin == nullptr || span.size < pattern.size()) {
            continue;
        }

        const auto end = span.size - pattern.size();
        for (std::size_t offset = 0; offset <= end; ++offset) {
            bool matched = true;
            for (std::size_t index = 0; index < pattern.size(); ++index) {
                if (!pattern[index].wildcard && span.begin[offset + index] != pattern[index].value) {
                    matched = false;
                    break;
                }
            }

            if (!matched) {
                continue;
            }

            results.push_back({
                reinterpret_cast<uintptr_t>(span.begin + offset),
                span.section_name,
            });

            if (results.size() >= max_results) {
                return results;
            }
        }
    }

    return results;
}

ScanOutcome ScanInSections(const PatternDefinition* definitions,
                          const std::size_t definition_count) {
    for (int pass = 0; pass < 2; ++pass) {
        const bool text_only = pass == 0;
        const auto sections = EnumerateMainModuleSections(text_only);
        if (sections.empty()) {
            continue;
        }

        for (std::size_t definition_index = 0; definition_index < definition_count; ++definition_index) {
            const auto& definition = definitions[definition_index];
            const auto pattern = ParsePattern(definition.text);
            const auto matches = ScanPattern(sections, pattern, 16);

            if (matches.size() == 1) {
                return {
                    static_cast<uintptr_t>(static_cast<std::intptr_t>(matches.front().address) + definition.hook_offset),
                    ScanStatus::Unique,
                };
            }

            if (matches.size() > 1) {
                return {
                    0,
                    ScanStatus::Ambiguous,
                };
            }
        }
    }

    const auto image_span = EnumerateMainModuleImageSpan();
    if (image_span.begin == nullptr || image_span.size == 0) {
        return {};
    }

    const std::vector<SectionSpan> image_spans{image_span};
    for (std::size_t definition_index = 0; definition_index < definition_count; ++definition_index) {
        const auto& definition = definitions[definition_index];
        const auto pattern = ParsePattern(definition.text);
        const auto matches = ScanPattern(image_spans, pattern, 16);

        if (matches.size() == 1) {
            return {
                static_cast<uintptr_t>(static_cast<std::intptr_t>(matches.front().address) + definition.hook_offset),
                ScanStatus::Unique,
            };
        }

        if (matches.size() > 1) {
            return {
                0,
                ScanStatus::Ambiguous,
            };
        }
    }

    return {};
}

}  // namespace

PlayerPointerCaptureTarget ScanForPlayerPointerCapture() {
    static constexpr PatternDefinition kPatterns[] = {
        {
            "primary",
            "0F B6 ? ? 8B ? ? 48 8B 58 40 48 8B 43 08 ? 8D ? 08 33 ? ? 85 ? ? 0F 44",
            7,
        },
        {
            "fallback",
            "48 8B 58 40 48 8B 43 08 ? 8D ? 08 33 ? ? 85 ? ? 0F 44",
            0,
        },
    };

    const auto outcome = ScanInSections(kPatterns, sizeof(kPatterns) / sizeof(kPatterns[0]));
    if (outcome.status == ScanStatus::Ambiguous) {
        Log("scanner: required pattern ambiguous");
        return {};
    }

    if (outcome.status != ScanStatus::Unique) {
        Log("scanner: required pattern missing");
        return {};
    }

    return {outcome.address};
}

uintptr_t ScanForJustCoreFunction() {
    static constexpr PatternDefinition kPatterns[] = {
        {
            "prologue-current",
            "48 8B C4 ?? ?? ?? 48 81 EC ?? ?? ?? ?? C5 78 29 40 ?? 41 B8 02 00 00 00",
            0,
        },
        {
            "body-current",
            "C5 78 29 40 ?? 41 B8 02 00 00 00 44 39 05 ?? ?? ?? ?? 4C 8B FA",
            -13,
        },
        {
            "primary",
            "48 8B C4 41 56 41 57 48 81 EC 98 00 00 00 C5 78 29 40 A8 41 B8 02 00 00 00",
            0,
        },
    };

    const auto outcome = ScanInSections(kPatterns, sizeof(kPatterns) / sizeof(kPatterns[0]));
    if (outcome.status == ScanStatus::Ambiguous) {
        Log("scanner: required pattern ambiguous");
        return 0;
    }

    if (outcome.status != ScanStatus::Unique) {
        Log("scanner: required pattern missing");
        return 0;
    }

    return outcome.address;
}

uintptr_t ScanForJustDistanceFinalCompareAccess() {
    static constexpr PatternDefinition kPatterns[] = {
        {
            "primary",
            "C5 F2 58 C8 C5 E2 59 DB C5 F8 2F CB 77 ? B0 01",
            0,
        },
    };

    const auto outcome = ScanInSections(kPatterns, sizeof(kPatterns) / sizeof(kPatterns[0]));
    if (outcome.status == ScanStatus::Ambiguous) {
        Log("scanner: required pattern ambiguous");
        return 0;
    }

    if (outcome.status != ScanStatus::Unique) {
        Log("scanner: required pattern missing");
        return 0;
    }

    return outcome.address;
}
