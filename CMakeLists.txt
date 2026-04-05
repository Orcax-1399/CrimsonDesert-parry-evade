cmake_minimum_required(VERSION 3.20)

project(parry-evade LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(SAFETYHOOK_BUILD_DOCS OFF CACHE BOOL "" FORCE)
set(SAFETYHOOK_BUILD_TEST OFF CACHE BOOL "" FORCE)
set(SAFETYHOOK_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
add_subdirectory(deps/safetyhook)

add_library(parry-evade SHARED
    src/config.cpp
    src/config_watcher.cpp
    src/dllmain.cpp
    src/hooks.cpp
    src/logger.cpp
    src/mod_logic.cpp
    src/scanner.cpp
)

target_include_directories(parry-evade PRIVATE src)
target_link_libraries(parry-evade PRIVATE safetyhook)

target_compile_definitions(parry-evade PRIVATE
    NOMINMAX
    UNICODE
    _UNICODE
    WIN32_LEAN_AND_MEAN
)

if(MSVC)
    target_compile_options(parry-evade PRIVATE
        $<$<COMPILE_LANGUAGE:CXX>:/utf-8>
        $<$<COMPILE_LANGUAGE:CXX>:/EHsc>
        $<$<COMPILE_LANGUAGE:CXX>:/W4>
        $<$<COMPILE_LANGUAGE:CXX>:/permissive->
    )
endif()

set_target_properties(parry-evade PROPERTIES
    OUTPUT_NAME "parry-evade"
    SUFFIX ".asi"
)
