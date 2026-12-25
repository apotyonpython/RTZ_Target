@echo off
setlocal EnableExtensions
cd /d "%~dp0"
where cl >nul 2>&1
if not errorlevel 1 goto compile
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "%VSWHERE%" goto missing
for /f "usebackq delims=" %%I in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VSROOT=%%I"
if not defined VSROOT goto missing
call "%VSROOT%\VC\Auxiliary\Build\vcvars64.bat"
if errorlevel 1 goto missing
:compile
if /i not "%VSCMD_ARG_TGT_ARCH%"=="x64" (
    echo Please run this from an x64 Native Tools Command Prompt for Visual Studio.
    pause
    exit /b 1
)
if not exist build mkdir build
cl /nologo /LD /O2 /MT /std:c++17 /EHsc /W4 /Iinclude rtz_wheel.cpp /Fo:build\rtz_wheel.obj /link /OUT:build\rtz-wheel.asi /IMPLIB:build\rtz-wheel.lib user32.lib kernel32.lib
if errorlevel 1 (
    echo Build failed. See compiler output above. No game files modified.
    pause
    exit /b 1
)
echo.
echo Built: "%CD%\build\rtz-wheel.asi"
echo Close the game and copy this ASI next to your active vise-menu.asi.
echo No game files were modified.
pause
exit /b 0
:missing
echo Microsoft Visual Studio 2022 C++ x64 Build Tools were not found.
echo Install the Desktop development with C++ workload, then retry.
pause
exit /b 1
