# libmaplibre_ivi.so: MapLibre Native rendered into a Flutter texture on
# ivi-homescreen. See docs/texture-plugin.md.
#
#   cmake -GNinja -S plugin/native -B build \
#     -DMLN_SOURCE_DIR=<maplibre-native> -DIHS_SOURCE_DIR=<ivi-homescreen>
#   PKG_CONFIG_PATH=<prefix with ivi-homescreen-shared.pc> ninja -C build
cmake_minimum_required(VERSION 3.24)
project(maplibre_ivi C CXX)

set(MLN_SOURCE_DIR "" CACHE PATH "MapLibre Native source tree")
set(IHS_SOURCE_DIR "" CACHE PATH "ivi-homescreen source tree (for the Flutter texture header)")
if(NOT MLN_SOURCE_DIR OR NOT IHS_SOURCE_DIR)
  message(FATAL_ERROR "Set MLN_SOURCE_DIR and IHS_SOURCE_DIR")
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# MapLibre's static libraries end up in our shared library.
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# MapLibre Native with OpenGL ES 3 over EGL, as the Wayland setup gives it.
set(MLN_WITH_OPENGL ON CACHE BOOL "" FORCE)
set(MLN_WITH_WAYLAND ON CACHE BOOL "" FORCE)
set(MLN_WITH_X11 OFF CACHE BOOL "" FORCE)
set(MLN_WITH_TOOLS OFF CACHE BOOL "" FORCE)
set(MLN_WITH_CLANG_TIDY OFF CACHE BOOL "" FORCE)
# The glTF model layer ("type": "gltf") is a plugin in MapLibre's tree, from
# mid-December 2026. Older trees build without it; mlivi_features() tells.
set(MLIVI_WITH_GLTF OFF)
if(EXISTS ${MLN_SOURCE_DIR}/plugins/plugins/gltf-layer/shared/cpp/gltf_shader_glsl.hpp)
  set(MLIVI_WITH_GLTF ON)
endif()
# Building shadows are not in MapLibre yet, only in a patched tree (see
# docs/shadows.md).
set(MLIVI_WITH_SHADOWS OFF)
file(STRINGS ${MLN_SOURCE_DIR}/include/mln/style/layers/fill_extrusion_layer.hpp
  MLIVI_SHADOW_API REGEX "setFillExtrusionShadowOpacity\\(")
if(MLIVI_SHADOW_API)
  set(MLIVI_WITH_SHADOWS ON)
endif()
# 3D terrain is a draft in MapLibre (see docs/terrain.md).
set(MLIVI_WITH_TERRAIN OFF)
if(EXISTS ${MLN_SOURCE_DIR}/include/mln/style/terrain.hpp)
  set(MLIVI_WITH_TERRAIN ON)
endif()
set(MLN_WITH_PLUGINS ${MLIVI_WITH_GLTF} CACHE BOOL "" FORCE)
add_subdirectory(${MLN_SOURCE_DIR} maplibre-native EXCLUDE_FROM_ALL)

find_package(PkgConfig REQUIRED)
pkg_check_modules(IHS_SHARED REQUIRED IMPORTED_TARGET ivi-homescreen-shared)
pkg_check_modules(EGL REQUIRED IMPORTED_TARGET egl)
pkg_check_modules(GLES REQUIRED IMPORTED_TARGET glesv2)

add_library(maplibre_ivi SHARED src/maplibre_ivi.cpp)
target_include_directories(maplibre_ivi
  PUBLIC include
  PRIVATE ${IHS_SOURCE_DIR}/third_party/flutter/shell/platform/common/public)
target_link_libraries(maplibre_ivi PRIVATE
  mbgl-core PkgConfig::IHS_SHARED PkgConfig::EGL PkgConfig::GLES)
if(MLIVI_WITH_GLTF)
  target_link_libraries(maplibre_ivi PRIVATE mln-gltf-layer)
  target_compile_definitions(maplibre_ivi PRIVATE MLIVI_WITH_GLTF=1)
endif()
if(MLIVI_WITH_SHADOWS)
  target_compile_definitions(maplibre_ivi PRIVATE MLIVI_WITH_SHADOWS=1)
endif()
if(MLIVI_WITH_TERRAIN)
  target_compile_definitions(maplibre_ivi PRIVATE MLIVI_WITH_TERRAIN=1)
endif()
message(STATUS "maplibre_ivi: glTF model layer ${MLIVI_WITH_GLTF}, building shadows ${MLIVI_WITH_SHADOWS}, 3D terrain ${MLIVI_WITH_TERRAIN}")
# MapLibre is built without RTTI; our classes derive from its classes.
target_compile_options(maplibre_ivi PRIVATE -fno-rtti)
set_target_properties(maplibre_ivi PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN ON)
# Only the C API leaves the library.
# The C++ runtime is linked in and hidden too (#72). ivi-homescreen is
# built with libc++, so without this our C++ runtime calls (exceptions,
# operator new) would go to its libc++abi while the rest of our code uses
# GCC's libstdc++. The two do not mix: exceptions are not caught and the
# heap gets corrupted.
target_link_options(maplibre_ivi PRIVATE
  -static-libstdc++ -static-libgcc -Wl,--exclude-libs,ALL -Wl,--no-undefined)
install(TARGETS maplibre_ivi LIBRARY DESTINATION lib)
