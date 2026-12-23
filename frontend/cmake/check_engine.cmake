# Stops a desktop build that would ship without the Go engine or with a syncter
# CLI of another version. The CMakeLists.txt of Linux and Windows include it
# while the bundle is installed: CMake configures only once, so a check there
# would miss a file that is removed or built later.
#
# Set by the caller: ENGINE_LIBRARY, SYNCTER_CLI, BUILD_COMMAND, SOURCE_DIR.
# Set by CMake: CMAKE_INSTALL_CONFIG_NAME (Debug, Profile or Release).

if(NOT EXISTS "${ENGINE_LIBRARY}")
  message(FATAL_ERROR
    "The Syncter engine is missing (${ENGINE_LIBRARY}), and the app cannot do "
    "anything without it. Run ${BUILD_COMMAND} in the repository root first.")
endif()

if(CMAKE_INSTALL_CONFIG_NAME MATCHES "^[Dd][Ee][Bb][Uu][Gg]$")
  if(NOT EXISTS "${SYNCTER_CLI}")
    message(WARNING
      "The app is built without the syncter CLI (${SYNCTER_CLI} is missing). "
      "Run ${BUILD_COMMAND} in the repository root to build it.")
  endif()
  return()
endif()

if(NOT EXISTS "${SYNCTER_CLI}")
  message(FATAL_ERROR
    "The syncter CLI is missing (${SYNCTER_CLI}). "
    "Run ${BUILD_COMMAND} in the repository root first.")
endif()

# build_ffi.sh gives the CLI a version that ends with this commit.
execute_process(COMMAND git describe --always --dirty --exclude "*"
  WORKING_DIRECTORY "${SOURCE_DIR}"
  OUTPUT_VARIABLE expected OUTPUT_STRIP_TRAILING_WHITESPACE
  RESULT_VARIABLE failed ERROR_QUIET)
if(failed)
  set(expected "dev")
endif()
execute_process(COMMAND "${SYNCTER_CLI}" version
  OUTPUT_VARIABLE actual OUTPUT_STRIP_TRAILING_WHITESPACE
  ERROR_VARIABLE actual_error)
# The build itself may touch tracked files, so "-dirty" says nothing here.
string(REGEX REPLACE "-dirty$" "" expected "${expected}")
string(REGEX REPLACE "-dirty$" "" commit "${actual}")
string(REGEX REPLACE "^.*-" "" commit "${commit}")
if(NOT commit STREQUAL expected)
  message(FATAL_ERROR
    "The engine and the syncter CLI are not built from this version of the "
    "source: the CLI is \"${actual}\", the source is \"${expected}\". "
    "Run ${BUILD_COMMAND} in the repository root again. ${actual_error}")
endif()
