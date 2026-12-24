cmake_minimum_required(VERSION 3.24)
project(reader_fixtures LANGUAGES CXX)

find_library(czi NAMES libCZI PATHS "${LIBCZI_ROOT}/lib" "${LIBCZI_ROOT}/lib64"
             NO_DEFAULT_PATH REQUIRED)
add_executable(reader-fixtures reader_fixtures.cpp)
target_compile_features(reader-fixtures PRIVATE cxx_std_17)
target_include_directories(reader-fixtures SYSTEM PRIVATE "${LIBCZI_ROOT}/include/libCZI")
target_link_libraries(reader-fixtures PRIVATE "${czi}")
if(MSVC)
  target_compile_definitions(reader-fixtures PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN)
  target_compile_options(reader-fixtures PRIVATE /utf-8)
endif()

# Resolve the executable and its configuration directory through CMake.
add_custom_target(generate-fixtures ALL
  COMMAND reader-fixtures
  WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
  DEPENDS reader-fixtures
  VERBATIM)
