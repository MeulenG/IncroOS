cmake_minimum_required(VERSION 3.22.1)

project("IncroOS")

enable_language(ASM_NASM)

option(MFOS "Building Target IncroOS" ON)
option(Barebones "Building Barebones" OFF)
set(BAKE_DIR ${CMAKE_SOURCE_DIR}/External/bake)

set (CMAKE_ASM_NASM_OBJECT_FORMAT elf64)
# Let's check for dependencies
set(CMAKE_MODULE_PATH "${CMAKE_SOURCE_DIR}/cmake/Modules")

if(MFOS)
    set(boot-dir ${CMAKE_SOURCE_DIR}/boot)
    set(kernel-dir ${CMAKE_SOURCE_DIR}/kernel)

    # Flags every kernel C file is built with, files add their own on top (warnings, -O2, -mno-sse).
    # -march pins the baseline x86-64 ISA, since compilers now default to newer CPUs.
    # -mno-red-zone, because interrupts would overwrite the 128 bytes below RSP.
    set(KERNEL_C_FLAGS -march=x86-64 -std=c99 -mcmodel=large -ffreestanding -fno-stack-protector -mno-red-zone)

    add_subdirectory(libs)
    add_subdirectory(boot)
    add_subdirectory(kernel)
    

    add_custom_command(
        OUTPUT ${CMAKE_BINARY_DIR}/KRNLDR.BIN
        WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
        COMMAND objcopy -O binary ${CMAKE_BINARY_DIR}/KRNLDR.ELF ${CMAKE_BINARY_DIR}/KRNLDR.BIN
        COMMENT "Converting ELF to BIN"
        DEPENDS ${CMAKE_BINARY_DIR}/KRNLDR.ELF
    )
    
    add_custom_target(KernelBin ALL DEPENDS KernelELF ${CMAKE_BINARY_DIR}/KRNLDR.BIN)

    option(AUTO_FETCH_SUBMODULES "Fetch submodules if missing" ON)

    if(NOT EXISTS ${BAKE_DIR}/CMakeLists.txt)
        if(AUTO_FETCH_SUBMODULES)
            message(STATUS "Submodule missing, fetching...")

            find_package(Git REQUIRED)

            execute_process(
                COMMAND ${GIT_EXECUTABLE} submodule update --init --recursive External/bake
                WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
                RESULT_VARIABLE result
            )

            if(NOT result EQUAL 0)
                message(FATAL_ERROR "Failed to fetch submodule")
            endif()
        else()
            message(FATAL_ERROR
                "Submodule 'bake' is missing.\n"
                "Run: git submodule update --init --recursive"
            )
        endif()
    endif()
    #add_subdirectory(${BAKE_DIR})

    # defaults to the bake submodule build (as in CI), override with -DMKCDK=<path> for a local bake checkout
    set(MKCDK ${BAKE_DIR}/build/bin/mkcdk CACHE FILEPATH "Path to the mkcdk disk image tool")

    # The generated VaFS packs validate_vafs mounts, see tests/vafs. test_pack runs on the build machine
    # and links libcommon, libvafs and zstd from the same bake build as mkcdk.
    get_filename_component(BAKE_BUILD_DIR ${MKCDK}/../.. ABSOLUTE)
    add_custom_command(
        OUTPUT ${CMAKE_BINARY_DIR}/test_pack
        COMMAND gcc -O2 -Wall -Wextra ${CMAKE_SOURCE_DIR}/tests/vafs/test_pack.c -o ${CMAKE_BINARY_DIR}/test_pack
                -I${BAKE_DIR}/libs/vafs/libvafs/include -I${BAKE_DIR}/libs/common/include
                -L${BAKE_BUILD_DIR}/libs/common -L${BAKE_BUILD_DIR}/lib -L${BAKE_BUILD_DIR}/bundled_zstd-prefix/lib
                -lcommon -lvafs -lvafs-blockcache -lzstd
        DEPENDS ${CMAKE_SOURCE_DIR}/tests/vafs/test_pack.c
        COMMENT "Compiling the VaFS test pack writer"
    )
    add_custom_command(
        OUTPUT ${CMAKE_BINARY_DIR}/VAFSRAW.PAK ${CMAKE_BINARY_DIR}/VAFSZST.PAK
        COMMAND ${CMAKE_BINARY_DIR}/test_pack raw ${CMAKE_BINARY_DIR}/VAFSRAW.PAK
        COMMAND ${CMAKE_BINARY_DIR}/test_pack zstd ${CMAKE_BINARY_DIR}/VAFSZST.PAK
        DEPENDS ${CMAKE_BINARY_DIR}/test_pack
        COMMENT "Generating VaFS test packs"
    )

    add_custom_command(
        OUTPUT disk.img
        COMMAND cd .. && ${MKCDK} -s 2G builder.yaml
        DEPENDS ${CMAKE_BINARY_DIR}/BOOT.SYS
                ${CMAKE_BINARY_DIR}/STAGE2.SYS
                ${CMAKE_BINARY_DIR}/KRNLDR.BIN
                ${CMAKE_BINARY_DIR}/VAFSRAW.PAK
                ${CMAKE_BINARY_DIR}/VAFSZST.PAK
                ${CMAKE_SOURCE_DIR}/tests/vafs/hello-world.pack
        COMMENT "Building Disk Image"
    )

    add_custom_target(disk-image ALL DEPENDS disk.img Boot stage2 KernelELF)

endif(MFOS)
