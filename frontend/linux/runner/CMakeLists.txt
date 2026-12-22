cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
#
# Flutter 3.50.x exports libunwind's _Unwind_* symbols from
# libflutter_linux_gtk.so (flutter/flutter#196402), so a C++ exception thrown
# inside a plugin unwinds with the engine's unwinder, the plugin's own catch
# never runs and the process aborts instead of returning a PlatformException.
# flutter_secure_storage_linux throws exactly that when the system keyring is
# locked or missing, which used to kill Syncter at startup on Linux
# (decisions 187-191). Linking libgcc_s first puts its unwinder back in
# charge; the engine fix (#196451) is not in any 3.50.x stable yet.
target_link_libraries(${BINARY_NAME} PRIVATE
  "-Wl,--push-state,--no-as-needed"
  gcc_s
  "-Wl,--pop-state")
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
