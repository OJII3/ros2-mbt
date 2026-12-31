cmake_minimum_required(VERSION 3.16)
project(rmw_fastrtps_standalone_mbt)

if(NOT CMAKE_C_STANDARD)
  set(CMAKE_C_STANDARD 11)
endif()
if(NOT CMAKE_CXX_STANDARD)
  set(CMAKE_CXX_STANDARD 17)
endif()
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(ament_cmake REQUIRED)
find_package(rmw REQUIRED)
find_package(rcutils REQUIRED)
find_package(rosidl_runtime_c REQUIRED)
find_package(rosidl_typesupport_fastrtps_c REQUIRED)
find_package(rosidl_typesupport_fastrtps_cpp REQUIRED)
find_package(fastcdr REQUIRED)
find_package(Threads REQUIRED)

set(MOONBIT_RMW_SOURCE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../.." CACHE PATH
  "Root of the ros2-mbt source tree containing rmw/c_api_impl")
get_filename_component(MOONBIT_RMW_SOURCE_ROOT "${MOONBIT_RMW_SOURCE_ROOT}" ABSOLUTE)

set(MOONBIT_RMW_ARCHIVE "" CACHE FILEPATH
  "Prebuilt rmw/c_api_impl MoonBit static archive. When empty the build runs `moon build`.")

if(NOT MOONBIT_RMW_ARCHIVE)
  find_program(MOON_EXECUTABLE moon)
  if(NOT MOON_EXECUTABLE)
    message(FATAL_ERROR
      "moon was not found on PATH and MOONBIT_RMW_ARCHIVE is not set. "
      "Install the MoonBit toolchain, or pass "
      "-DMOONBIT_RMW_ARCHIVE=/path/to/libmoonbit_rmw.a.")
  endif()

  set(MOON_CC_WRAPPER "${MOONBIT_RMW_SOURCE_ROOT}/scripts/moon-cc-fpic.sh")
  if(NOT EXISTS "${MOON_CC_WRAPPER}")
    message(FATAL_ERROR
      "moon-cc-fpic.sh wrapper is missing under "
      "MOONBIT_RMW_SOURCE_ROOT (${MOONBIT_RMW_SOURCE_ROOT}): ${MOON_CC_WRAPPER}")
  endif()

  execute_process(
    COMMAND "${CMAKE_COMMAND}" -E env
      "MOON_CC_WRAPPER=${MOON_CC_WRAPPER}"
      "${MOON_EXECUTABLE}" build --release --target native --output-json rmw/c_api_impl
    WORKING_DIRECTORY "${MOONBIT_RMW_SOURCE_ROOT}"
    RESULT_VARIABLE moon_result
    OUTPUT_VARIABLE moon_output
    ERROR_VARIABLE moon_error)
  if(NOT moon_result EQUAL 0)
    message(FATAL_ERROR
      "`moon build --release --target native rmw/c_api_impl` failed in "
      "${MOONBIT_RMW_SOURCE_ROOT}:\n${moon_output}\n${moon_error}")
  endif()

  string(REPLACE "\n" ";" moon_lines "${moon_output}")
  foreach(line IN LISTS moon_lines)
    if(line MATCHES "\"package\":\"OJII3/ros2-mbt/rmw/c_api_impl\"" AND
       line MATCHES "\"path\":\"([^\"]+)\"")
      set(moon_archive "${CMAKE_MATCH_1}")
    endif()
  endforeach()
  if(NOT moon_archive OR NOT EXISTS "${moon_archive}")
    set(moon_archive
      "${MOONBIT_RMW_SOURCE_ROOT}/_build/native/release/build/rmw/c_api_impl/c_api_impl.a")
  endif()
  if(NOT EXISTS "${moon_archive}")
    message(FATAL_ERROR
      "could not find the rmw/c_api_impl MoonBit archive after `moon build`. "
      "Pass -DMOONBIT_RMW_ARCHIVE=/path/to/libmoonbit_rmw.a.")
  endif()
  set(MOONBIT_RMW_ARCHIVE "${moon_archive}")
elseif(NOT EXISTS "${MOONBIT_RMW_ARCHIVE}")
  message(FATAL_ERROR
    "MOONBIT_RMW_ARCHIVE points to a missing file: ${MOONBIT_RMW_ARCHIVE}")
endif()
message(STATUS "MoonBit rmw archive: ${MOONBIT_RMW_ARCHIVE}")

set(MOONBIT_RMW_SHIM_DIR "${MOONBIT_RMW_SOURCE_ROOT}/rmw/c_api_impl/shim")
file(GLOB RMW_SHIM_C_SOURCES CONFIGURE_DEPENDS "${MOONBIT_RMW_SHIM_DIR}/*.c")
file(GLOB RMW_SHIM_CXX_SOURCES CONFIGURE_DEPENDS "${MOONBIT_RMW_SHIM_DIR}/*.cpp")
if(NOT RMW_SHIM_C_SOURCES AND NOT RMW_SHIM_CXX_SOURCES)
  message(FATAL_ERROR
    "no C ABI shim sources found in ${MOONBIT_RMW_SHIM_DIR}")
endif()

add_library(rmw_fastrtps_standalone_mbt SHARED
  ${RMW_SHIM_C_SOURCES}
  ${RMW_SHIM_CXX_SOURCES})

set_source_files_properties("${MOONBIT_RMW_SHIM_DIR}/rmw_bridge.c" PROPERTIES
  COMPILE_OPTIONS "-fvisibility=default")

set_target_properties(rmw_fastrtps_standalone_mbt PROPERTIES
  OUTPUT_NAME rmw_fastrtps_standalone_mbt
  C_VISIBILITY_PRESET hidden
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN ON)

target_compile_options(rmw_fastrtps_standalone_mbt PRIVATE
  -Wall -Wextra -Wno-unused-parameter)
target_include_directories(rmw_fastrtps_standalone_mbt PRIVATE
  "${MOONBIT_RMW_SHIM_DIR}")

ament_target_dependencies(rmw_fastrtps_standalone_mbt
  rmw
  rcutils
  rosidl_runtime_c
  rosidl_typesupport_fastrtps_c
  rosidl_typesupport_fastrtps_cpp)
target_link_libraries(rmw_fastrtps_standalone_mbt fastcdr)

target_link_options(rmw_fastrtps_standalone_mbt PRIVATE
  "-Wl,--version-script=${MOONBIT_RMW_SHIM_DIR}/rmw.map"
  "-Wl,--whole-archive" "${MOONBIT_RMW_ARCHIVE}" "-Wl,--no-whole-archive")
target_link_libraries(rmw_fastrtps_standalone_mbt
  Threads::Threads
  ${CMAKE_DL_LIBS})
if(NOT APPLE)
  target_link_libraries(rmw_fastrtps_standalone_mbt m)
  target_link_options(rmw_fastrtps_standalone_mbt PRIVATE "-Wl,--no-undefined")
endif()

install(TARGETS rmw_fastrtps_standalone_mbt
  LIBRARY DESTINATION lib
  ARCHIVE DESTINATION lib
  RUNTIME DESTINATION bin)

ament_export_libraries(rmw_fastrtps_standalone_mbt)

register_rmw_implementation(
  "c:rosidl_typesupport_c:rosidl_typesupport_fastrtps_c:rosidl_typesupport_introspection_c"
  "cpp:rosidl_typesupport_cpp:rosidl_typesupport_fastrtps_cpp:rosidl_typesupport_introspection_cpp")

ament_package()
