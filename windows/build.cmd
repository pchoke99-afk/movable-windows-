@echo off
rem Builds build\MovableWindows.exe and runs the layout tests.
rem Needs Visual Studio or its Build Tools with "Desktop development with C++".
setlocal
cd /d "%~dp0"
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
set "VS="
if exist "%VSWHERE%" for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VS=%%i"
if not defined VS (echo Visual Studio with the C++ tools was not found. & exit /b 1)
call "%VS%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
if not exist build mkdir build
set "FLAGS=/nologo /std:c++20 /utf-8 /EHsc /O2 /MT /W4 /DUNICODE /D_UNICODE /Fobuild\"
cl %FLAGS% tests\layout_tests.cpp /Fe:build\layout_tests.exe || exit /b 1
build\layout_tests.exe || exit /b 1
cl %FLAGS% src\main.cpp /Fe:build\MovableWindows.exe /link /SUBSYSTEM:WINDOWS /MANIFEST:EMBED /MANIFESTUAC:NO /MANIFESTINPUT:src\app.manifest user32.lib gdi32.lib shell32.lib advapi32.lib dwmapi.lib || exit /b 1
echo Built %CD%\build\MovableWindows.exe
