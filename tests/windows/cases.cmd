@echo off
rem The cmd.exe runner's cases, run inside a Windows VM by run-on-vm.sh; check_cases.py
rem reads what this prints: "=== <case>", the runner's output, "--- exit <status>".
setlocal
cd /d C:\sac
if exist var rmdir /s /q var
if exist .silence.toml del .silence.toml
set "CI="
set "VERBOSE="

echo === version
call silence.cmd --version
echo --- exit %errorlevel%

echo === ok
call silence.cmd ok-step cmd /c echo hello
echo --- exit %errorlevel%
echo === ok-log
type var\tmp\ok-step.log

echo === fail-tail
call silence.cmd --tail 3 count count-to-ten.cmd 7
echo --- exit %errorlevel%

echo === proxy
set "MY_VARIABLE=kept"
echo from-stdin| call silence.cmd proxy show-inputs.cmd "an argument"
echo --- exit %errorlevel%
echo === proxy-log
type var\tmp\proxy.log
set "MY_VARIABLE="

echo === separators
call silence.cmd --tail=1 separators cmd /c echo a=b,c;d
echo --- exit %errorlevel%
echo === separators-log
type var\tmp\separators.log

echo === quoted-ampersand
call silence.cmd amp cmd /c "echo one&echo two"
echo --- exit %errorlevel%
echo === quoted-ampersand-log
type var\tmp\amp.log

echo === progress
call silence.cmd --every 1 slow count-slowly.cmd
echo --- exit %errorlevel%

echo === verbose
set "CI=true"
call silence.cmd stream count-to-ten.cmd 3
echo --- exit %errorlevel%
set "CI="

echo === rotation
for %%R in (1 2 3 4) do call silence.cmd --keep 2 again cmd /c echo run %%R >nul
dir /b var\tmp\again*
type var\tmp\again.1.log

echo === show-config
> .silence.toml echo every = '5'
>> .silence.toml echo max_size = "1K"
set "SILENCE_KEEP=3"
call silence.cmd --tail 4 --show-config
echo --- exit %errorlevel%
set "SILENCE_KEEP="

echo === max-size
call silence.cmd big count-to-ten.cmd 0 200 >nul
call silence.cmd big cmd /c exit 0 >nul
dir /b var\tmp\big*
del .silence.toml

echo === usage-unknown-option
call silence.cmd --frobnicate label cmd /c exit 0 2>&1
echo --- exit %errorlevel%
echo === usage-bad-number
call silence.cmd --tail many label cmd /c exit 0 2>&1
echo --- exit %errorlevel%
echo === usage-no-command
call silence.cmd only-a-label 2>&1
echo --- exit %errorlevel%

echo === missing-program
call silence.cmd missing no-such-program-anywhere
echo --- exit %errorlevel%

echo === label-with-slash
call silence.cmd "web/unit tests" cmd /c exit 0 >nul
dir /b "var\tmp\web-unit-tests.log"

echo === fast
call silence.cmd fast cmd /c exit 0
echo --- exit %errorlevel%

echo === help
call silence.cmd --help
echo --- exit %errorlevel%
rem Three runs, each in a fresh cmd.exe started in the same second (as the npm entry point
rem and agents start them): %RANDOM% repeats there, their markers must not.
echo === fresh-processes
for /l %%I in (1,1,3) do cmd /d /c silence.cmd fresh%%I cmd /c echo x
echo --- exit %errorlevel%

echo === end
