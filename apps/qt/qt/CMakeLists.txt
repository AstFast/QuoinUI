cmake_minimum_required(VERSION 3.24)
project(quoin_desktop LANGUAGES CXX)
include(CTest)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Quick QuickControls2 Gui LinguistTools ShaderTools GuiPrivate)
qt_standard_project_setup()
configure_file("${CMAKE_CURRENT_SOURCE_DIR}/qt.conf"
               "${CMAKE_CURRENT_BINARY_DIR}/qt.conf" COPYONLY)
if(BUILD_TESTING)
    add_executable(quoin_file_ops_test tests/file_ops_test.cpp)
    target_include_directories(quoin_file_ops_test PRIVATE src)
    target_link_libraries(quoin_file_ops_test PRIVATE Qt6::Core)
    add_test(NAME desktop_file_ops COMMAND quoin_file_ops_test)
endif()

# The kernel this window is built against. The default is the sibling checkout; a build against
# another tree names it with `-DQUOIN_ROOT=...`, which is what keeps the two repositories apart.
set(QUOIN_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../QuoinHLE" CACHE PATH
    "QuoinHLE kernel source checkout")
set(RUST_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../bridge")
set(RUST_TARGET_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../out/qt/bridge-target")
set(QUOIN_RUST_TARGET "" CACHE STRING "Rust target triple for the desktop bridge")
if(NOT QUOIN_RUST_TARGET)
    if(MINGW)
        set(QUOIN_RUST_TARGET "x86_64-pc-windows-gnu")
    else()
        execute_process(COMMAND rustc -vV
            OUTPUT_VARIABLE RUST_VERSION_INFO
            COMMAND_ERROR_IS_FATAL ANY)
        string(REGEX MATCH "host: ([^\r\n]+)" RUST_HOST_MATCH "${RUST_VERSION_INFO}")
        if(NOT RUST_HOST_MATCH)
            message(FATAL_ERROR "Cannot determine the Rust host target")
        endif()
        set(QUOIN_RUST_TARGET "${CMAKE_MATCH_1}")
    endif()
endif()
# The core's debug diagnostics follow Rust's profile, independently of C++ assertions.
set(RUST_PROFILE "$<IF:$<CONFIG:Debug>,dev,release>")
set(RUST_OUTPUT_PROFILE "$<IF:$<CONFIG:Debug>,debug,release>")
set(RUST_LIB "${RUST_TARGET_DIR}/${QUOIN_RUST_TARGET}/${RUST_OUTPUT_PROFILE}/libquoin_desktop_bridge.a")

file(GLOB_RECURSE RUST_SOURCES CONFIGURE_DEPENDS "${RUST_DIR}/src/*.rs")
# The bridge links the HLE core by path, so a core file is a dependency of the static library too.
# Without this the library is only rebuilt when a *bridge* file changes, and a core change reaches
# the front end one `cargo build` later — a stale bridge that silently keeps yesterday's answers.
file(GLOB_RECURSE CORE_SOURCES CONFIGURE_DEPENDS "${QUOIN_ROOT}/src/*.rs")
file(GLOB_RECURSE UI_FONT_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/../../../crates/fonts/src/*.rs")
file(GLOB_RECURSE UI_FONT_ASSETS CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets/fonts/*.bbf")
foreach(locale IN ITEMS en zh ja ko)
    foreach(size IN ITEMS 12 16 24 32)
        if(NOT EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets/fonts/quoin/${locale}/quoin-${locale}-${size}.bbf")
            message(FATAL_ERROR "Missing built-in ${locale}/${size}px font: run node tools/build-region-fonts.mjs")
        endif()
    endforeach()
endforeach()
set(BRIDGE_BUILD_COMMAND "${CMAKE_COMMAND}" -E env "CARGO_TARGET_DIR=${RUST_TARGET_DIR}" cargo build --target "${QUOIN_RUST_TARGET}" --profile "${RUST_PROFILE}" --locked --manifest-path "${RUST_DIR}/Cargo.toml")
if(MINGW)
    # Compile the bridge's C dependencies with the same CRT/toolchain as Qt.
    get_filename_component(QUOIN_MINGW_BIN "${CMAKE_CXX_COMPILER}" DIRECTORY)
    set(BRIDGE_BUILD_COMMAND "${CMAKE_COMMAND}" -E env
        "CC=${QUOIN_MINGW_BIN}/gcc.exe" "AR=${QUOIN_MINGW_BIN}/ar.exe" "CARGO_TARGET_DIR=${RUST_TARGET_DIR}"
        cargo build --target "${QUOIN_RUST_TARGET}" --profile "${RUST_PROFILE}" --locked --manifest-path "${RUST_DIR}/Cargo.toml")
endif()
add_custom_command(
    OUTPUT "${RUST_LIB}"
    COMMAND ${BRIDGE_BUILD_COMMAND}
    DEPENDS ${RUST_SOURCES} ${CORE_SOURCES} ${UI_FONT_ASSETS} ${UI_FONT_SOURCES}
            "${CMAKE_CURRENT_SOURCE_DIR}/../../../shared/log-privacy.rs"
            "${CMAKE_CURRENT_SOURCE_DIR}/../../../shared/privacy-cases.json"
            "${CMAKE_CURRENT_SOURCE_DIR}/../../../crates/fonts/Cargo.toml"
            "${RUST_DIR}/Cargo.toml" "${RUST_DIR}/Cargo.lock"
            "${QUOIN_ROOT}/Cargo.toml" "${QUOIN_ROOT}/Cargo.lock"
    WORKING_DIRECTORY "${RUST_DIR}"
    COMMENT "Building quoin_desktop_bridge (staticlib)"
    VERBATIM
)
add_custom_target(quoin_bridge DEPENDS "${RUST_LIB}")

# The icon the repository ships is one SVG that carries a PNG; `tools/make-icon.py` derives the two
# shapes below from it, and neither is generated during a build (a machine without Pillow still
# compiles). `app-icon.png` is the window icon via the resource system, and the `.ico` is the
# executable's own icon, which Windows reads from the resource section rather than from Qt.
set(APP_ICON_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets")
foreach(icon IN ITEMS app-icon.png app-icon.ico)
    if(NOT EXISTS "${APP_ICON_DIR}/${icon}")
        message(FATAL_ERROR
            "missing ${APP_ICON_DIR}/${icon}: run `python tools/make-icon.py`, which derives it "
            "from the repository's assets/app-icon.svg")
    endif()
endforeach()
if(WIN32)
    # Forward slashes: `windres` treats a backslash as an escape inside the string this lands in.
    file(TO_CMAKE_PATH "${APP_ICON_DIR}/app-icon.ico" APP_ICON_NATIVE)
    configure_file("${CMAKE_CURRENT_SOURCE_DIR}/app-icon.rc.in"
                   "${CMAKE_CURRENT_BINARY_DIR}/app-icon.rc" @ONLY)
    set(APP_ICON_RC "${CMAKE_CURRENT_BINARY_DIR}/app-icon.rc")
endif()

qt_add_executable(quoin_desktop
    src/main.cpp
    src/Bridge.cpp
    src/Language.cpp
    src/Bridge.h
    src/WifiHost.cpp
    src/WifiHost.h
    src/GameItem.cpp
    src/GameItem.h
    src/GameRhiItem.cpp
    src/GameRhiItem.h
    ${APP_ICON_RC}
)
# The GPU frame: one fragment shader does the upscale, the enhancement and the colour pass.
add_custom_command(TARGET quoin_desktop POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
        "${CMAKE_CURRENT_SOURCE_DIR}/qt.conf" "$<TARGET_FILE_DIR:quoin_desktop>/qt.conf"
    COMMENT "Keeping Qt deployment paths relative")
qt_add_shaders(quoin_desktop "game_shaders"
    PREFIX "/shaders"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/shaders"
    FILES
        shaders/game.vert
        shaders/game.frag
)

add_dependencies(quoin_desktop quoin_bridge)
if(BUILD_TESTING)
    add_test(NAME desktop_bridge COMMAND quoin_desktop --bridge-self-test)
    file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/key-hold-empty")
    add_test(NAME desktop_key_hold COMMAND quoin_desktop -platform offscreen --root "${CMAKE_CURRENT_BINARY_DIR}/key-hold-empty" --demo --key-hold-self-test)
    set_tests_properties(desktop_key_hold PROPERTIES TIMEOUT 20 ENVIRONMENT "QT_QUICK_BACKEND=software")
    foreach(mode IN ITEMS write read)
        add_test(NAME desktop_workspace_${mode} COMMAND quoin_desktop -platform offscreen
            --workspace-self-test ${mode} --workspace-test-home "${CMAKE_CURRENT_BINARY_DIR}/workspace-self-test")
        set_tests_properties(desktop_workspace_${mode} PROPERTIES TIMEOUT 20 ENVIRONMENT "QT_QUICK_BACKEND=software")
    endforeach()
    set_tests_properties(desktop_workspace_write PROPERTIES FIXTURES_SETUP workspace_settings)
    set_tests_properties(desktop_workspace_read PROPERTIES FIXTURES_REQUIRED workspace_settings)
    if(WIN32)
        get_filename_component(QUOIN_QT_PREFIX "${Qt6_DIR}/../../.." ABSOLUTE)
        set_property(TEST desktop_key_hold APPEND PROPERTY ENVIRONMENT "QT_QPA_PLATFORM_PLUGIN_PATH=${QUOIN_QT_PREFIX}/plugins/platforms")
        set_property(TEST desktop_workspace_write desktop_workspace_read APPEND PROPERTY ENVIRONMENT "QT_QPA_PLATFORM_PLUGIN_PATH=${QUOIN_QT_PREFIX}/plugins/platforms")
    endif()
endif()
file(GLOB DEVICE_PROFILES CONFIGURE_DEPENDS "${QUOIN_ROOT}/assets/devices/*.json")
qt_add_resources(quoin_desktop "release_notice_data"
    PREFIX "/release"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets"
    FILES "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets/release-notice.json")
qt_add_resources(quoin_desktop "release_notice_policy"
    PREFIX "/release"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/../../../shared"
    FILES "${CMAKE_CURRENT_SOURCE_DIR}/../../../shared/release-notice.mjs")
qt_add_resources(quoin_desktop "device_profiles"
    PREFIX "/devices"
    BASE "${QUOIN_ROOT}/assets/devices"
    FILES ${DEVICE_PROFILES})
file(GLOB_RECURSE FONT_NOTICES CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets/fonts/quoin/*.txt"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets/fonts/quoin/*.json")
qt_add_resources(quoin_desktop "font_notices"
    PREFIX "/font-licenses"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets/fonts/quoin"
    FILES ${FONT_NOTICES})
set_target_properties(quoin_desktop PROPERTIES WIN32_EXECUTABLE TRUE)


qt_add_resources(quoin_desktop "appicon"
    PREFIX "/"
    BASE "${APP_ICON_DIR}"
    FILES "${APP_ICON_DIR}/app-icon.png"
)

target_include_directories(quoin_desktop PRIVATE src "${RUST_DIR}/include")

target_link_libraries(quoin_desktop PRIVATE
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::Gui
    # QRhi types (texture, pipeline, shader resource bindings) live in the private Gui module.
    Qt6::GuiPrivate
)

# The Rust archive is pulled in as a group: its objects reference each other,
# and a single archive pass would otherwise leave late symbols unresolved.
target_link_libraries(quoin_desktop PRIVATE
    "-Wl,--start-group" "${RUST_LIB}" "-Wl,--end-group"
)

if(WIN32)
    target_link_libraries(quoin_desktop PRIVATE
        ws2_32 mswsock userenv advapi32 bcrypt ntdll
        ole32 oleaut32 uuid shell32 gdi32 user32 winmm wlanapi bthprops
        iphlpapi crypt32 dbghelp comdlg32 comctl32
    )

    # The vgmstream feature links its codec DLLs dynamically; Windows resolves them beside the
    # executable, so the release's x64 set is copied after every link. The Rust staticlib leaves
    # `__imp_*` references for this link, and linking the DLLs directly would record their internal
    # export names (libcelt-0.dll) instead of the files shipped beside the exe. The import
    # libraries are generated from the release's .def files for that reason.
    set(VGMSTREAM_LIB_DIR "${QUOIN_ROOT}/third_party/vgmstream/ext_libs")
    set(VGMSTREAM_DLL_DIR "${VGMSTREAM_LIB_DIR}/dll-x64")
    file(GLOB VGMSTREAM_CODEC_DLLS CONFIGURE_DEPENDS "${VGMSTREAM_DLL_DIR}/*.dll")
    file(GLOB VGMSTREAM_DEFS CONFIGURE_DEPENDS "${VGMSTREAM_LIB_DIR}/*.def")
    set(VGMSTREAM_IMPORT_DIR "${CMAKE_CURRENT_BINARY_DIR}/vgmstream-imports")
    file(MAKE_DIRECTORY "${VGMSTREAM_IMPORT_DIR}")
    set(VGMSTREAM_IMPORT_LIBS)
    foreach(def IN LISTS VGMSTREAM_DEFS)
        get_filename_component(name "${def}" NAME_WE)
        if(EXISTS "${VGMSTREAM_DLL_DIR}/${name}.dll")
            set(import_lib "${VGMSTREAM_IMPORT_DIR}/lib${name}.dll.a")
            add_custom_command(OUTPUT "${import_lib}"
                COMMAND "${CMAKE_DLLTOOL}" -m i386:x86-64 -d "${def}"
                        -D "${name}.dll" -l "${import_lib}"
                DEPENDS "${def}"
                VERBATIM)
            list(APPEND VGMSTREAM_IMPORT_LIBS "${import_lib}")
        endif()
    endforeach()
    if(VGMSTREAM_IMPORT_LIBS)
        add_custom_target(vgmstream_imports DEPENDS ${VGMSTREAM_IMPORT_LIBS})
        add_dependencies(quoin_desktop vgmstream_imports)
        target_link_libraries(quoin_desktop PRIVATE ${VGMSTREAM_IMPORT_LIBS})
    endif()
    if(VGMSTREAM_CODEC_DLLS)
        add_custom_command(TARGET quoin_desktop POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different
                    ${VGMSTREAM_CODEC_DLLS} "$<TARGET_FILE_DIR:quoin_desktop>"
            COMMENT "Copying vgmstream codec DLLs")
    endif()
endif()

set_source_files_properties(qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
set_source_files_properties(qml/KeyLabels.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

# Translations. The catalogues under `i18n/` are the source of truth and are compiled by
# `lrelease` into the executable's resource system at `:/i18n`, one `.qm` per language. English is
# the source language, so it has no catalogue: a machine whose language is not on this list reads
# the strings as written.
set(TRANSLATION_LANGS zh_CN zh_TW ko ja)
set(TRANSLATION_TS)
foreach(lang IN LISTS TRANSLATION_LANGS)
    list(APPEND TRANSLATION_TS "${CMAKE_CURRENT_SOURCE_DIR}/i18n/quoin_${lang}.ts")
endforeach()

qt_add_lrelease(quoin_desktop
    TS_FILES ${TRANSLATION_TS}
    QM_FILES_OUTPUT_VARIABLE TRANSLATION_QM
    LRELEASE_OPTIONS -silent
)
qt_add_resources(quoin_desktop "translations"
    PREFIX "/i18n"
    BASE "${CMAKE_CURRENT_BINARY_DIR}"
    FILES ${TRANSLATION_QM}
)

qt_add_qml_module(quoin_desktop
    URI Quoin
    VERSION 1.0
    QML_FILES
        qml/Main.qml
        qml/Theme.qml
        qml/AppearancePanel.qml
        qml/LibraryGuide.qml
        qml/WorkspaceDecoration.qml
        qml/KeyLabels.qml
        qml/CoverArt.qml
        qml/NavItem.qml
        qml/SectionHead.qml
        qml/GameCard.qml
        qml/ToggleSwitch.qml
        qml/Segmented.qml
        qml/QPanel.qml
        qml/QRow.qml
        qml/LibraryView.qml
        qml/InputView.qml
        qml/GraphicsView.qml
        qml/SettingsView.qml
        qml/SoundBankView.qml
        qml/FontView.qml
        qml/DeviceFields.qml
        qml/HandsetView.qml
        qml/LogView.qml
        qml/AboutView.qml
        qml/ReleaseNotice.qml
        qml/RunView.qml
        qml/PackDrawer.qml
)
