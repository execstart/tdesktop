# Linux builds of the code generators that Telegram's build runs.
cmake_minimum_required(VERSION 3.25)
project(hosttools LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_AUTOMOC ON)
find_package(Qt6 REQUIRED COMPONENTS Core Gui Svg)

set(src ${TDESKTOP}/Telegram)
file(GLOB common ${src}/codegen/codegen/common/*.cpp)
foreach(name lang style emoji)
    file(GLOB sources ${src}/codegen/codegen/${name}/*.cpp)
    add_executable(codegen_${name} ${sources} ${common} ${src}/lib_base/base/crc32hash.cpp)
    target_include_directories(codegen_${name} PRIVATE ${src}/codegen ${src}/lib_base ${src}/lib_crl ${src}/lib_rpl)
    target_link_libraries(codegen_${name} PRIVATE Qt6::Core Qt6::Gui Qt6::Svg)
endforeach()

add_executable(zxcvbn_dictgen ${src}/ThirdParty/zxcvbn/dict-generate.cpp)
target_compile_options(zxcvbn_dictgen PRIVATE -w)
add_executable(zxcvbn_translit
    ${src}/SourceFiles/_other/zxcvbn_translit.cpp
    ${src}/SourceFiles/ui/passcode_strength_translit.cpp)
target_include_directories(zxcvbn_translit PRIVATE ${src}/SourceFiles)

set(BUILD_TESTING OFF)
set(BUILD_DOC OFF)
set(BUILD_EXAMPLES OFF)
add_subdirectory(${TDESKTOP}/cmake/external/glib/cppgir cppgir)
