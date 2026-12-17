cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Use the encoded defines Flutter passes to the Dart compiler.
get_directory_property(flutter_env DIRECTORY "${FLUTTER_MANAGED_DIR}"
  DEFINITION FLUTTER_TOOL_ENVIRONMENT)
list(FILTER flutter_env INCLUDE REGEX "^DART_DEFINES=")
string(REGEX REPLACE "^DART_DEFINES=" "" defines "${flutter_env}")
set(identity_script "${CMAKE_SOURCE_DIR}/../tool/build_identity.dart")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${identity_script}")
get_directory_property(sdk DIRECTORY "${FLUTTER_MANAGED_DIR}" DEFINITION FLUTTER_ROOT)
execute_process(
  COMMAND "${sdk}/bin/cache/dart-sdk/bin/dart.exe" "${identity_script}" "${defines}"
    "${FLUTTER_VERSION_MAJOR}.${FLUTTER_VERSION_MINOR}.${FLUTTER_VERSION_PATCH}"
    "${FLUTTER_VERSION_BUILD}"
  RESULT_VARIABLE result OUTPUT_VARIABLE channel
)
if(NOT result EQUAL 0 OR NOT channel MATCHES "^(Stable|Beta)$")
  message(FATAL_ERROR "Cannot verify Flutter build identity")
endif()
if(channel STREQUAL "Beta")
  target_compile_definitions(${BINARY_NAME} PRIVATE PROJECTOR_GRID_BETA)
endif()

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
