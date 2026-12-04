@echo off
rem Install the `silence` runners on Windows from cmd.exe, without PowerShell, Python or Node
rem (for machines whose policy blocks PowerShell scripts):
rem
rem   curl -fsSL https://raw.githubusercontent.com/bitecode-dev/silence-is-golden/main/install.cmd -o "%TEMP%\install-silence.cmd" && "%TEMP%\install-silence.cmd"
rem
rem It takes both runners from a released version of the npm package (the registry serves every
rem release over HTTPS): silence.cmd for cmd.exe and PowerShell, and silence, the sh script,
rem for Git Bash. They go to %USERPROFILE%\.local\bin, added to your user PATH when it is not
rem on it. Uses curl.exe and tar.exe, which Windows 10 1803 and later ship.
rem
rem   SILENCE_VERSION      the version to install (default: the latest release)
rem   SILENCE_INSTALL_DIR  where to put the runners (default: %USERPROFILE%\.local\bin)
rem   SILENCE_REGISTRY     the npm registry to read (default: https://registry.npmjs.org)
rem
rem No labels or goto: served raw from GitHub this file has LF line endings, which break them.
setlocal EnableDelayedExpansion
if not defined SILENCE_REGISTRY set "SILENCE_REGISTRY=https://registry.npmjs.org"
if not defined SILENCE_INSTALL_DIR set "SILENCE_INSTALL_DIR=%USERPROFILE%\.local\bin"
set "silence_package=silence-is-golden-cli"
set "silence_download=%TEMP%\silence-install-%RANDOM%%RANDOM%"
mkdir "!silence_download!" 2>nul || (echo silence install: cannot create !silence_download! 1>&2& exit /b 1)

if not defined SILENCE_VERSION (
    curl.exe -fsSL "!SILENCE_REGISTRY!/-/package/!silence_package!/dist-tags" -o "!silence_download!\dist-tags.json" || (echo silence install: cannot reach !SILENCE_REGISTRY! 1>&2& rd /s /q "!silence_download!"& exit /b 1)
    rem {"latest":"1.2.3"}: the second token between { } : , is the version, quoted.
    for /f "usebackq tokens=2 delims={}:," %%V in ("!silence_download!\dist-tags.json") do set "SILENCE_VERSION=%%~V"
)
if not defined SILENCE_VERSION (echo silence install: no latest version at !SILENCE_REGISTRY! 1>&2& rd /s /q "!silence_download!"& exit /b 1)

curl.exe -fsSL "!SILENCE_REGISTRY!/!silence_package!/-/!silence_package!-!SILENCE_VERSION!.tgz" -o "!silence_download!\package.tgz" || (echo silence install: cannot download !silence_package! !SILENCE_VERSION! 1>&2& rd /s /q "!silence_download!"& exit /b 1)
tar.exe -xzf "!silence_download!\package.tgz" -C "!silence_download!" package/bin/silence package/bin/silence.cmd || (echo silence install: no runners in !silence_package! !SILENCE_VERSION! 1>&2& rd /s /q "!silence_download!"& exit /b 1)
if not exist "!SILENCE_INSTALL_DIR!\" mkdir "!SILENCE_INSTALL_DIR!"
copy /y "!silence_download!\package\bin\silence" "!SILENCE_INSTALL_DIR!\silence" >nul
copy /y "!silence_download!\package\bin\silence.cmd" "!SILENCE_INSTALL_DIR!\silence.cmd" >nul
rd /s /q "!silence_download!"
for /f "delims=" %%I in ('call "!SILENCE_INSTALL_DIR!\silence.cmd" --version') do echo installed %%I in !SILENCE_INSTALL_DIR! ^(silence.cmd, and silence for Git Bash^)

rem The user PATH, read and written in the registry (setx would cut it at 1024 characters).
set "silence_user_path="
for /f "tokens=2,*" %%A in ('reg query HKCU\Environment /v Path 2^>nul ^| findstr /i /r /c:"^ *Path "') do set "silence_user_path=%%B"
rem Whether the folder is on it: removing ";<folder>;" (case-insensitive) changes the text. No
rem pipe here: each side of a pipe is a new cmd.exe, without this script's delayed expansion.
set "silence_path_check=;!silence_user_path!;"
if /i "!silence_path_check:;%SILENCE_INSTALL_DIR%;=!"=="!silence_path_check!" (
    if defined silence_user_path (
        reg add HKCU\Environment /v Path /t REG_EXPAND_SZ /d "!SILENCE_INSTALL_DIR!;!silence_user_path!" /f >nul
    ) else (
        reg add HKCU\Environment /v Path /t REG_EXPAND_SZ /d "!SILENCE_INSTALL_DIR!" /f >nul
    )
    echo added !SILENCE_INSTALL_DIR! to your user PATH: open a new terminal to use silence
)
exit /b 0
