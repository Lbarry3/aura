cmake_minimum_required(VERSION 3.21)

project(Aura
    VERSION 1.2
    LANGUAGES CXX
)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
set(CMAKE_AUTOUIC ON)

# Quick Controls is no longer used: the UI is fully custom.
find_package(Qt6 6.8 REQUIRED COMPONENTS
    Quick
    Network
)

qt_standard_project_setup(REQUIRES 6.8)

qt_add_executable(aura
    main.cpp
)

qt_add_qml_module(aura
    URI Aura
    VERSION 1.0

    QML_FILES
        Main.qml
)

target_link_libraries(aura
    PRIVATE
        Qt6::Quick
        Qt6::Network
)

# Qt keywords (signals/slots/emit) clash with some Windows headers.
target_compile_definitions(aura PRIVATE QT_NO_KEYWORDS)

if(WIN32)
    target_link_libraries(aura
        PRIVATE
            windowsapp   # C++/WinRT (media session)
            ole32        # COM
            winmm        # timeBeginPeriod (steady visualizer frame rate)
            mmdevapi     # ActivateAudioInterfaceAsync (per-app audio capture)
    )

    target_compile_definitions(aura
        PRIVATE
            WIN32_LEAN_AND_MEAN
            NOMINMAX
            _WIN32_WINNT=0x0A00
    )

    if(MSVC)
        target_compile_options(aura PRIVATE /EHsc /permissive- /utf-8 /Zc:__cplusplus /MP)
    endif()
endif()

set_target_properties(aura PROPERTIES
    WIN32_EXECUTABLE TRUE
)
