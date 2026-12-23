cmake_minimum_required(VERSION 3.21)
project(remote CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(SDL3 CONFIG REQUIRED)
find_package(FFMPEG REQUIRED)

add_executable(remote
    src/main.cpp
    src/devices.cpp
    src/link.cpp
    src/capture.cpp
    src/sound.cpp
    src/recorder.cpp
    src/shape.cpp
)
target_compile_options(remote PRIVATE -Wall -Wextra)
target_include_directories(remote PRIVATE ${FFMPEG_INCLUDE_DIRS})
target_link_directories(remote PRIVATE ${FFMPEG_LIBRARY_DIRS})
target_link_libraries(remote PRIVATE SDL3::SDL3 ${FFMPEG_LIBRARIES})
