@echo off
rem show-inputs.cmd <argument>: print stdin's first line, MY_VARIABLE, the argument and the directory.
set /p "first_line="
echo %first_line%^|%MY_VARIABLE%^|%~1^|%CD%
