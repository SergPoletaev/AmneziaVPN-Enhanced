cmake_minimum_required(VERSION 3.25)
project(VoPreNAwgOverlayProbe LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_AUTOMOC ON)
find_package(Qt6 6.10.1 REQUIRED COMPONENTS Core Network RemoteObjects)
if(NOT EXISTS "${EXACT_SOURCE_DIR}/client/core/utils/domainRouting.cpp")
    message(FATAL_ERROR "Exact RC13 compiler source required")
endif()
add_executable(vopren_awg_overlay overlay.cpp
    "${EXACT_SOURCE_DIR}/client/core/utils/domainRouting.cpp"
    "${EXACT_SOURCE_DIR}/client/core/utils/routeModes.h")
qt_add_repc_replicas(vopren_awg_overlay ../../stage33/service-probe/ipc_interface.rep)
target_include_directories(vopren_awg_overlay PRIVATE "${CMAKE_CURRENT_BINARY_DIR}" "${EXACT_SOURCE_DIR}/client")
target_link_libraries(vopren_awg_overlay PRIVATE Qt6::Core Qt6::Network Qt6::RemoteObjects)
