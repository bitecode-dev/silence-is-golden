@echo off
rem count-to-ten.cmd <exit status> [repeat]: print 1 to 10 (repeat times), exit with the status.
setlocal
set "repeat=%~2"
if not defined repeat set "repeat=1"
for /l %%R in (1,1,%repeat%) do for /l %%N in (1,1,10) do echo %%N
exit /b %~1
