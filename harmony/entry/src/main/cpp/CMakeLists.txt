cmake_minimum_required(VERSION 3.16)
project(velalink_vpn LANGUAGES CXX)

set(CORE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/${OHOS_ARCH}")
if(NOT EXISTS "${CORE_DIR}/libvelacore.so")
  message(FATAL_ERROR "Build mihomo first using harmony/native/build-core.ps1")
endif()

add_library(velacore SHARED IMPORTED)
set_target_properties(velacore PROPERTIES
  IMPORTED_LOCATION "${CORE_DIR}/libvelacore.so"
  IMPORTED_NO_SONAME TRUE)
add_library(vpnbridge SHARED vpn_bridge.cpp)
target_compile_features(vpnbridge PRIVATE cxx_std_17)
target_link_libraries(vpnbridge PRIVATE velacore libace_napi.z.so)
