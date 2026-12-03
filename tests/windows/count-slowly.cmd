@echo off
rem count-slowly.cmd: print 1/3 to 3/3 done, a second apart.
for /l %%N in (1,1,3) do (
    echo %%N/3 done
    ping -n 2 127.0.0.1 >nul
)
