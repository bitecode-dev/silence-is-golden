@echo off
rem Run cases.cmd against an installed silence (no silence.cmd in C:\sac): %1 is pypi or npm,
rem which puts that install's folder first on PATH. Prints which silence.cmd cmd.exe finds,
rem then the cases.
setlocal EnableDelayedExpansion
if "%~1"=="pypi" set "install_folder=%USERPROFILE%\.local\bin"
set "PATH=C:\node;%PATH%"
rem npm's global folder: %APPDATA%\npm with Node's MSI installer, the Node folder with its zip.
if "%~1"=="npm" for /f "delims=" %%P in ('npm prefix -g') do set "install_folder=%%P"
set "PATH=!install_folder!;%PATH%"
if exist C:\sac\silence.cmd del C:\sac\silence.cmd
set "found_silence="
for /f "delims=" %%S in ('where silence.cmd 2^>nul') do if not defined found_silence set "found_silence=%%S"
echo found !found_silence!
rem The cases must run this registry's install, not one left on PATH by another.
if /i not "!found_silence!"=="!install_folder!\silence.cmd" (
    echo not the %~1 install ^(expected !install_folder!\silence.cmd^): no cases run
    exit /b 1
)
call C:\sac\cases.cmd
