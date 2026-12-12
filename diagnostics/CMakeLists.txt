cmake_minimum_required(VERSION 3.16)
project(VoPreNDiagnostics LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_AUTOMOC ON)
find_package(Qt6 REQUIRED COMPONENTS Core Network Test Quick Concurrent)
enable_testing()
add_executable(test_egress testEgress.cpp)
target_link_libraries(test_egress PRIVATE Qt6::Core Qt6::Network Qt6::Test)
add_test(NAME EgressProbeTest COMMAND test_egress -o "${CMAKE_CURRENT_BINARY_DIR}/EgressProbeTest.txt,txt" -o "${CMAKE_CURRENT_BINARY_DIR}/EgressProbeTest.xml,xml")
# Compile the actual patched controller, not a substitute.
add_library(system_controller_compile OBJECT ../candidate/client/ui/controllers/systemController.cpp ../candidate/client/ui/controllers/systemController.h)
target_link_libraries(system_controller_compile PRIVATE Qt6::Core Qt6::Network Qt6::Quick Qt6::Concurrent)

add_executable(test_quality testQuality.cpp)
target_link_libraries(test_quality PRIVATE Qt6::Core Qt6::Network Qt6::Test)
add_test(NAME QualityProbeTest COMMAND test_quality -o "${CMAKE_CURRENT_BINARY_DIR}/QualityProbeTest.txt,txt" -o "${CMAKE_CURRENT_BINARY_DIR}/QualityProbeTest.xml,xml")

add_executable(test_browser_report testBrowserReport.cpp)
target_link_libraries(test_browser_report PRIVATE Qt6::Core Qt6::Test)
add_test(NAME BrowserReportTest COMMAND test_browser_report -o "${CMAKE_CURRENT_BINARY_DIR}/BrowserReportTest.txt,txt" -o "${CMAKE_CURRENT_BINARY_DIR}/BrowserReportTest.xml,xml")

add_executable(test_diagnostics_qml testDiagnosticsQml.cpp)
target_link_libraries(test_diagnostics_qml PRIVATE Qt6::Quick Qt6::Test)
target_compile_definitions(test_diagnostics_qml PRIVATE VOPREN_QML_ROOT="${CMAKE_CURRENT_SOURCE_DIR}/../candidate/client/ui/qml")
qt_add_resources(test_diagnostics_qml diagnostics_icons
    PREFIX "/images" BASE ../candidate/client/images
    FILES ../candidate/client/images/controls/x-circle.svg)
add_test(NAME DiagnosticsQmlTest COMMAND test_diagnostics_qml -o "${CMAKE_CURRENT_BINARY_DIR}/DiagnosticsQmlTest.txt,txt" -o "${CMAKE_CURRENT_BINARY_DIR}/DiagnosticsQmlTest.xml,xml")
set_tests_properties(DiagnosticsQmlTest PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_CONTROLS_STYLE=Basic")
