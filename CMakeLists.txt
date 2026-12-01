cmake_minimum_required(VERSION 3.18)
project(VeyonInternetControlPlugin LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

add_compile_definitions(QT_NO_VERSION_TAGGING)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Widgets Network)

# Generate veyonconfig.h expected by Veyon core headers.
# Veyon 4.11.5+ accepts plugins built for its exact version only.
set(VEYON_VERSION_STRING "4.10.2" CACHE STRING "Veyon version targeted by this plugin build")
if(NOT VEYON_VERSION_STRING MATCHES "^([0-9]+)\\.([0-9]+)\\.([0-9]+)$")
    message(FATAL_ERROR "VEYON_VERSION_STRING must be a semantic version such as 4.11.6")
endif()
set(VERSION_MAJOR "${CMAKE_MATCH_1}")
set(VERSION_MINOR "${CMAKE_MATCH_2}")
set(VERSION_PATCH "${CMAKE_MATCH_3}")
set(VERSION_STRING "${VEYON_VERSION_STRING}")
set(VEYON_PLUGIN_DIR "plugins")
set(VEYON_TRANSLATIONS_DIR "translations")
set(CMAKE_EXECUTABLE_SUFFIX ".exe")
set(CMAKE_SHARED_LIBRARY_SUFFIX ".dll")

configure_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/deps/veyon/core/src/veyonconfig.h.in
    ${CMAKE_CURRENT_BINARY_DIR}/veyonconfig.h
)

# Reference official installed veyon-core.dll for linking
set(VEYON_INSTALL_DIR "C:/Program Files/Veyon")
add_library(veyon-core SHARED IMPORTED GLOBAL)
set_target_properties(veyon-core PROPERTIES
    IMPORTED_LOCATION "${VEYON_INSTALL_DIR}/veyon-core.dll"
    IMPORTED_IMPLIB "${VEYON_INSTALL_DIR}/veyon-core.dll"
)

# Plugin target
add_library(internetcontrol SHARED
    src/AllowedSitesCatalog.h
    src/VeyonPluginBuildVersion.cpp
    src/InternetControlPlugin.cpp
    src/InternetControlPlugin.h
    src/InternetControlDialog.cpp
    src/InternetControlDialog.h
    src/platform/WindowsFirewallManager.cpp
    src/platform/WindowsFirewallManager.h
    src/platform/WindowsAudioManager.cpp
    src/platform/WindowsAudioManager.h
    src/platform/WindowsPolicyManager.cpp
    src/platform/WindowsPolicyManager.h
    src/resources/internetcontrol.qrc
)

target_include_directories(internetcontrol PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}/src/platform
    ${CMAKE_CURRENT_SOURCE_DIR}/deps/veyon/core/src
    ${CMAKE_CURRENT_SOURCE_DIR}/deps/veyon/core/src/Configuration
    ${CMAKE_CURRENT_BINARY_DIR}
)

target_link_libraries(internetcontrol PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    Qt6::Network
    veyon-core
    iphlpapi
    ws2_32
    userenv
    advapi32
    ole32
    oleaut32
    dnsapi
)

add_executable(test_loader test_loader.cpp)
target_include_directories(test_loader PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/deps/veyon/core/src
    ${CMAKE_CURRENT_BINARY_DIR}
)
target_link_libraries(test_loader PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    Qt6::Network
    veyon-core
)

set_target_properties(internetcontrol PROPERTIES
    PREFIX ""
    OUTPUT_NAME "internetcontrol"
)

# Custom target to deploy directly to Veyon plugins directory
add_custom_target(deploy
    COMMAND ${CMAKE_COMMAND} -E copy "$<TARGET_FILE:internetcontrol>" "${VEYON_INSTALL_DIR}/plugins/internetcontrol.dll"
    DEPENDS internetcontrol
    COMMENT "Deploying internetcontrol.dll to ${VEYON_INSTALL_DIR}/plugins/"
)
