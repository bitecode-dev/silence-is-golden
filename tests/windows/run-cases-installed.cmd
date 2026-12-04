@echo off
rem Run cases.cmd against an installed silence (no silence.cmd in C:\sac): %1 is pypi or npm,
rem which puts that install's folder first on PATH. Prints which silence.cmd cmd.exe finds,
rem then the cases.
if "%~1"=="pypi" set "PATH=%USERPROFILE%\.local\bin;%PATH%"
if "%~1"=="npm" set "PATH=%APPDATA%\npm;C:\node;%PATH%"
if exist C:\sac\silence.cmd del C:\sac\silence.cmd
for /f "delims=" %%S in ('where silence.cmd 2^>nul') do (echo found %%S& goto :found)
echo found nothing
:found
call C:\sac\cases.cmd
