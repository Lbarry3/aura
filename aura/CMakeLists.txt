cmake_minimum_required(VERSION 3.21)

project(Aura
    VERSION 1.0
    LANGUAGES CXX
)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
set(CMAKE_AUTOUIC ON)

find_package(Qt6 6.8 REQUIRED COMPONENTS
    Quick
    QuickControls2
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
        Qt6::QuickControls2
        Qt6::Network
)

if(WIN32)

    target_link_libraries(aura
        PRIVATE
            windowsapp
            avrt
    )

    target_compile_definitions(aura
        PRIVATE
            WIN32_LEAN_AND_MEAN
            NOMINMAX
            _WIN32_WINNT=0x0A00
    )

endif()

set_target_properties(aura PROPERTIES
    WIN32_EXECUTABLE TRUE
)

install(TARGETS aura
    RUNTIME DESTINATION .
)
