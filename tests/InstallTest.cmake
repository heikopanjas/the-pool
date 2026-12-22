if(NOT EXISTS "${BUILD_DIR}/cmake_install.cmake")
    message(FATAL_ERROR "Pass the configured ThreadPool build directory")
endif()
set(prefix "${BUILD_DIR}/consumer-install")
set(consumer "${BUILD_DIR}/consumer-build")
file(REMOVE_RECURSE "${prefix}" "${consumer}")
execute_process(COMMAND "${CMAKE_COMMAND}" --install "${BUILD_DIR}" --prefix "${prefix}" --config "${CONFIG}"
    COMMAND_ERROR_IS_FATAL ANY)
execute_process(COMMAND "${CMAKE_COMMAND}" -S "${CMAKE_CURRENT_LIST_DIR}/consumer" -B "${consumer}"
    -G "${GENERATOR}" "-DCMAKE_CXX_COMPILER=${COMPILER}" "-DCMAKE_BUILD_TYPE=${CONFIG}"
    "-DCMAKE_PREFIX_PATH=${prefix}"
    COMMAND_ERROR_IS_FATAL ANY)
execute_process(COMMAND "${CMAKE_COMMAND}" --build "${consumer}" --config "${CONFIG}" COMMAND_ERROR_IS_FATAL ANY)
if(WIN32)
    set(ENV{PATH} "${prefix}/bin;$ENV{PATH}")
endif()
execute_process(COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${consumer}" -C "${CONFIG}" --output-on-failure --no-tests=error
    COMMAND_ERROR_IS_FATAL ANY)
