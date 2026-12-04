@echo off
rem silence.cmd: run one command with its output in a log file, to save tokens. One line on
rem success, the log's tail on failure, a progress line every 30 s while it runs.
rem
rem The Windows twin of bin/silence (POSIX sh), for cmd.exe: plain batch, so nothing needs
rem signing and no execution policy applies. `silence --help` documents the options;
rem docs/configuration.md the settings and their precedence, docs/windows.md what differs.
rem Every internal variable starts with _silence_: the command inherits this environment.
setlocal EnableExtensions DisableDelayedExpansion
if "%~1"=="--silence-internal-watch" goto :run_watcher

set "_silence_version=0.1.4"
set "_silence_script=%~f0"
rem The raw command line, unquoted on purpose: quoted parts keep their & | < > literal.
set _silence_args=%*

rem --- options ---------------------------------------------------------------------------
set "_silence_explicit_config=%SILENCE_CONFIG%"
set "_silence_explicit_config_source=env SILENCE_CONFIG"
if not defined SILENCE_CONFIG set "_silence_explicit_config="
set "_silence_is_show_config="
set /a _silence_token_count=0
:parse_options
set "_silence_option=%~1"
if not defined _silence_option goto :options_done
if "%~1"=="--" (set /a _silence_token_count+=1 & shift & goto :options_done)
if /i "%~1"=="-h" goto :print_help
if /i "%~1"=="--help" goto :print_help
if "%~1"=="-V" goto :print_version
if /i "%~1"=="--version" goto :print_version
if /i "%~1"=="--show-config" (set "_silence_is_show_config=1" & set /a _silence_token_count+=1 & shift & goto :parse_options)
if "%~1"=="-v" (set "_silence_option_verbose=true" & set /a _silence_token_count+=1 & shift & goto :parse_options)
if /i "%~1"=="--verbose" (set "_silence_option_verbose=true" & set /a _silence_token_count+=1 & shift & goto :parse_options)
if "%~1"=="-q" (set "_silence_option_verbose=false" & set /a _silence_token_count+=1 & shift & goto :parse_options)
if /i "%~1"=="--quiet" (set "_silence_option_verbose=false" & set /a _silence_token_count+=1 & shift & goto :parse_options)
set "_silence_option_setting="
if /i "%~1"=="--config" set "_silence_option_setting=config"
if /i "%~1"=="--log-dir" set "_silence_option_setting=log_dir"
if /i "%~1"=="--tail" set "_silence_option_setting=tail"
if /i "%~1"=="--every" set "_silence_option_setting=every"
if /i "%~1"=="--progress" set "_silence_option_setting=progress"
if /i "%~1"=="--keep" set "_silence_option_setting=keep"
if /i "%~1"=="--max-age" set "_silence_option_setting=max_age"
if /i "%~1"=="--max-size" set "_silence_option_setting=max_size"
if defined _silence_option_setting goto :read_option_value
if "%_silence_option:~0,1%"=="-" (
    set "_silence_usage_error=unknown option %~1"
    goto :fail_usage
)
goto :options_done
:read_option_value
if "%~2"=="" (
    set "_silence_usage_error=%~1 needs a value"
    goto :fail_usage
)
if "%_silence_option_setting%"=="config" (
    set "_silence_explicit_config=%~2"
    set "_silence_explicit_config_source=option --config"
) else (
    set "_silence_option_%_silence_option_setting%=%~2"
)
set /a _silence_token_count+=2
shift
shift
goto :parse_options
:options_done

rem --- settings: defaults, files, environment, options -----------------------------------
setlocal EnableDelayedExpansion
set "_silence_top="
for /f "delims=" %%T in ('git rev-parse --show-toplevel 2^>nul') do set "_silence_top=%%T"
if not defined _silence_top set "_silence_top=%CD%"
set "_silence_top=!_silence_top:/=\!"
for %%P in ("!_silence_top!") do set "_silence_project=%%~nxP"
set "_silence_known_settings=log_dir tail every progress verbose keep max_age max_size"
call :set_setting log_dir "{top}\var\tmp" default
call :set_setting tail 20 default
call :set_setting every 30 default
set "_silence_value_progress=(built-in: a percentage or an N/M count)"
set "_silence_source_progress=default"
call :set_setting verbose false default
call :set_setting keep 1 default
call :set_setting max_age 7 default
call :set_setting max_size 50M default

if defined XDG_CONFIG_HOME (
    set "_silence_user_config=%XDG_CONFIG_HOME%\silence\config.toml"
) else (
    set "_silence_user_config=%USERPROFILE%\.config\silence\config.toml"
)
set "_silence_project_config=!_silence_top!\.silence.toml"
set "_silence_files_report="
for %%F in ("!_silence_user_config!" "!_silence_project_config!") do (
    if exist "%%~F" (
        call :load_settings_file "%%~F"
        set "_silence_files_report=!_silence_files_report!;  %%~F (read)"
    ) else (
        set "_silence_files_report=!_silence_files_report!;  %%~F (none)"
    )
)
if defined _silence_explicit_config (
    if not exist "!_silence_explicit_config!" (
        set "_silence_usage_error=no settings file !_silence_explicit_config! (!_silence_explicit_config_source!)"
        goto :fail_usage
    )
    call :load_settings_file "!_silence_explicit_config!"
    set "_silence_files_report=!_silence_files_report!;  !_silence_explicit_config! (read, !_silence_explicit_config_source!)"
)

call :load_setting_from_environment log_dir SILENCE_LOG_DIR QUIET_LOG_DIR
call :load_setting_from_environment tail SILENCE_TAIL QUIET_TAIL
call :load_setting_from_environment every SILENCE_EVERY QUIET_EVERY
call :load_setting_from_environment progress SILENCE_PROGRESS QUIET_PROGRESS
call :load_setting_from_environment keep SILENCE_KEEP
call :load_setting_from_environment max_age SILENCE_MAX_AGE
call :load_setting_from_environment max_size SILENCE_MAX_SIZE
if defined SILENCE_VERBOSE (
    call :set_setting verbose "!SILENCE_VERBOSE!" "env SILENCE_VERBOSE"
) else (
    for %%V in (VERBOSE CI) do (
        if defined %%V (
            set "_silence_flag=!%%V!"
            if /i not "!_silence_flag!"=="0" if /i not "!_silence_flag!"=="false" if /i not "!_silence_flag!"=="no" (
                if not "!_silence_source_verbose:~0,4!"=="env " call :set_setting verbose true "env %%V"
            )
        )
    )
)
for %%S in (!_silence_known_settings!) do (
    if defined _silence_option_%%S (
        set "_silence_option_name=%%S"
        set "_silence_option_name=!_silence_option_name:_=-!"
        call :set_setting %%S "!_silence_option_%%S!" "option --!_silence_option_name!"
    )
)

if defined _silence_is_show_config (
    echo silence !_silence_version!
    echo settings files, lowest precedence first:
    for %%F in ("!_silence_files_report:;=" "!") do if not "%%~F"=="" echo(%%~F
    for %%S in (!_silence_known_settings!) do (
        set "_silence_padded_name=%%S         "
        echo(!_silence_padded_name:~0,9! = !_silence_value_%%S!   ^(!_silence_source_%%S!^)
    )
    echo {top} = !_silence_top!
    exit /b 0
)

rem --- validation ------------------------------------------------------------------------
for %%S in (tail every keep max_age) do call :require_whole_number %%S || goto :fail_usage
call :size_in_kib "!_silence_value_max_size!" || (
    set "_silence_usage_error=max_size must be a size such as 50M, 512K or 0, got "!_silence_value_max_size!" (from !_silence_source_max_size!)"
    goto :fail_usage
)
set "_silence_is_verbose="
for %%B in (1 true yes on) do if /i "!_silence_value_verbose!"=="%%B" set "_silence_is_verbose=1"

if "%~1"=="" (
    set "_silence_usage_error=a label and a command are needed"
    goto :fail_usage
)
set "_silence_label=%~1"
set /a _silence_token_count+=1
call :strip_leading_tokens
if not defined _silence_command (
    set "_silence_usage_error=a label and a command are needed"
    goto :fail_usage
)

set "_silence_log_dir=!_silence_value_log_dir:/=\!"
if "!_silence_log_dir!"=="~" set "_silence_log_dir=%USERPROFILE%"
if "!_silence_log_dir:~0,2!"=="~\" set "_silence_log_dir=%USERPROFILE%!_silence_log_dir:~1!"
call set "_silence_log_dir=%%_silence_log_dir:{top}=!_silence_top!%%"
call set "_silence_log_dir=%%_silence_log_dir:{project}=!_silence_project!%%"
set "_silence_is_absolute="
if "!_silence_log_dir:~1,1!"==":" set "_silence_is_absolute=1"
if "!_silence_log_dir:~0,1!"=="\" set "_silence_is_absolute=1"
if not defined _silence_is_absolute set "_silence_log_dir=!_silence_top!\!_silence_log_dir!"
if not exist "!_silence_log_dir!\" mkdir "!_silence_log_dir!" 2>nul
if not exist "!_silence_log_dir!\" (
    echo silence: cannot create the log directory !_silence_log_dir! 1>&2
    exit /b 125
)
set "_silence_safe_label=!_silence_label!"
for %%C in ("/" "\" ":" "?" "<" ">" "|" " ") do set "_silence_safe_label=!_silence_safe_label:%%~C=-!"
set "_silence_log=!_silence_log_dir!\!_silence_safe_label!.log"
call :rotate_label_logs
type nul >"!_silence_log!" 2>nul || (
    echo silence: cannot write !_silence_log! 1>&2
    exit /b 125
)

rem --- run ---------------------------------------------------------------------------------
call :reserve_run_directory || exit /b 125
set "_silence_started_marker=!_silence_run_directory!\started"
set "_silence_done_marker=!_silence_run_directory!\done"
set "_silence_watcher_done_marker=!_silence_run_directory!\watcher-done"
set "_silence_waiting_marker=!_silence_run_directory!\waiting"
set "_silence_lock=!_silence_run_directory!\lock"
call :now_in_seconds _silence_start_seconds
set "_silence_has_watcher="
if defined _silence_is_verbose set "_silence_has_watcher=1"
if !_silence_value_every! gtr 0 set "_silence_has_watcher=1"
rem The watcher starts before the lock is taken, so it does not inherit the lock's handle.
if defined _silence_has_watcher start "" /b cmd /d /c ""!_silence_script!" --silence-internal-watch"
call :run_command_holding_lock 9>"!_silence_lock!"
set "_silence_status=!errorlevel!"
call :now_in_seconds _silence_end_seconds
set /a _silence_elapsed=_silence_end_seconds-_silence_start_seconds
if !_silence_elapsed! lss 0 set /a _silence_elapsed+=86400
rem Wait for the watcher's last lines, so none comes after the result line; a run shorter
rem than one progress interval has none to wait for. The waiting marker is written before
rem the done marker, so the watcher knows who removes the run directory: the main script
rem when it waits, the watcher otherwise.
if defined _silence_has_watcher (
    set "_silence_is_waiting="
    if defined _silence_is_verbose set "_silence_is_waiting=1"
    if !_silence_elapsed! geq !_silence_value_every! set "_silence_is_waiting=1"
    if defined _silence_is_waiting type nul >"!_silence_waiting_marker!"
    type nul >"!_silence_done_marker!"
    if defined _silence_is_waiting (
        set /a _silence_wait_rounds=0
        call :wait_for_watcher
        del "!_silence_waiting_marker!" "!_silence_watcher_done_marker!" 2>nul
        rd "!_silence_run_directory!" 2>nul
    )
) else (
    del "!_silence_started_marker!" "!_silence_lock!" 2>nul
    rd "!_silence_run_directory!" 2>nul
)

if "!_silence_status!"=="0" (
    echo ok   !_silence_label! ^(!_silence_elapsed!s^)
) else (
    echo FAIL !_silence_label! ^(exit !_silence_status!, !_silence_elapsed!s^), full output: !_silence_log!
    if not defined _silence_is_verbose if !_silence_value_tail! gtr 0 call :print_log_from_line tail
)
exit /b !_silence_status!

rem --- subroutines -------------------------------------------------------------------------

rem reserve_run_directory: create %TEMP%\silence-<random> for this run's markers. mkdir fails
rem when the folder exists, so two runs never share one: %RANDOM% is seeded from the clock in
rem seconds, and two cmd.exe started in the same second draw the same numbers.
:reserve_run_directory
set /a _silence_reserve_attempts=0
:reserve_run_directory_attempt
set "_silence_run_directory=%TEMP%\silence-!RANDOM!!RANDOM!"
mkdir "!_silence_run_directory!" 2>nul && exit /b 0
set /a _silence_reserve_attempts+=1
if !_silence_reserve_attempts! lss 50 goto :reserve_run_directory_attempt
echo silence: cannot create a folder in %TEMP% for the run's markers 1>&2
exit /b 125

:run_command_holding_lock
type nul >"!_silence_started_marker!"
rem /s strips the outer quotes: the child parses the command as typed at a prompt.
cmd /d /s /c "!_silence_command!" >"!_silence_log!" 2>&1
exit /b

:wait_for_watcher
if exist "!_silence_watcher_done_marker!" exit /b 0
if !_silence_wait_rounds! geq 5 exit /b 0
set /a _silence_wait_rounds+=1
ping -n 2 127.0.0.1 >nul
goto :wait_for_watcher

rem set_setting <name> <value> <source>: record a setting's value and where it came from.
:set_setting
set "_silence_value_%~1=%~2"
set "_silence_source_%~1=%~3"
exit /b 0

rem load_setting_from_environment <name> <variable> [<older variable>]
:load_setting_from_environment
if defined %~2 (
    call :set_setting %~1 "!%~2!" "env %~2"
    exit /b 0
)
if "%~3"=="" exit /b 0
if defined %~3 call :set_setting %~1 "!%~3!" "env %~3"
exit /b 0

rem load_settings_file <file>: `key = value` lines, `#` comment lines, blank lines.
:load_settings_file
for /f "tokens=1* delims=:" %%A in ('findstr /n "^" "%~1"') do (
    set "_silence_line_number=%%A"
    set "_silence_config_line=%%B"
    if defined _silence_config_line call :apply_settings_line "%~1"
)
exit /b 0

:apply_settings_line
for /f "tokens=*" %%A in ("!_silence_config_line!") do set "_silence_config_line=%%A"
if "!_silence_config_line:~0,1!"=="#" exit /b 0
set "_silence_config_key="
set "_silence_config_value="
for /f "tokens=1* delims==" %%K in ("!_silence_config_line!") do (
    set "_silence_config_key=%%K"
    set "_silence_config_value=%%L"
)
if "!_silence_config_key!"=="!_silence_config_line!" (
    echo silence: %~1:!_silence_line_number!: not a "key = value" line, ignored 1>&2
    exit /b 0
)
call :trim _silence_config_key
call :trim _silence_config_value
set "_silence_double_quote=""
if "!_silence_config_value:~0,1!!_silence_config_value:~-1!"=="''" set "_silence_config_value=!_silence_config_value:~1,-1!"
if "!_silence_config_value:~0,1!"=="!_silence_double_quote!" if "!_silence_config_value:~-1!"=="!_silence_double_quote!" (
    set "_silence_config_value=!_silence_config_value:~1,-1!"
    set "_silence_config_value=!_silence_config_value:\\=\!"
)
for %%H in (enforce enforce_extra enforce_except) do if "!_silence_config_key!"=="%%H" exit /b 0
for %%S in (!_silence_known_settings!) do if "!_silence_config_key!"=="%%S" (
    call :set_setting %%S "!_silence_config_value!" "%~1"
    exit /b 0
)
echo silence: %~1:!_silence_line_number!: unknown setting "!_silence_config_key!", ignored 1>&2
exit /b 0

rem trim <variable>: strip spaces and tabs at both ends.
:trim
for /f "tokens=*" %%A in ("!%~1!") do set "%~1=%%A"
:trim_end
if not defined %~1 exit /b 0
if "!%~1:~-1!"==" " (set "%~1=!%~1:~0,-1!" & goto :trim_end)
if "!%~1:~-1!"=="	" (set "%~1=!%~1:~0,-1!" & goto :trim_end)
exit /b 0

rem require_whole_number <name>: fails, with _silence_usage_error set, unless only digits.
:require_whole_number
set "_silence_number=!_silence_value_%~1!"
set "_silence_non_digits=x"
if defined _silence_number (
    set "_silence_non_digits="
    for /f "delims=0123456789" %%X in ("!_silence_number!") do set "_silence_non_digits=%%X"
)
if not defined _silence_non_digits exit /b 0
set "_silence_usage_error=%~1 must be a whole number, got "!_silence_number!" (from !_silence_source_%~1!)"
exit /b 1

rem size_in_kib <size>: _silence_max_size_kib from 50M, 512K, 2G or bytes; fails otherwise.
:size_in_kib
set "_silence_size=%~1"
if not defined _silence_size exit /b 1
set "_silence_size_suffix=!_silence_size:~-1!"
if /i "!_silence_size_suffix!"=="B" set "_silence_size=!_silence_size:~0,-1!"
if not defined _silence_size exit /b 1
set "_silence_size_suffix=!_silence_size:~-1!"
set "_silence_size_factor="
if /i "!_silence_size_suffix!"=="K" set "_silence_size_factor=1"
if /i "!_silence_size_suffix!"=="M" set "_silence_size_factor=1024"
if /i "!_silence_size_suffix!"=="G" set "_silence_size_factor=1048576"
if defined _silence_size_factor set "_silence_size=!_silence_size:~0,-1!"
if not defined _silence_size exit /b 1
set "_silence_non_digits="
for /f "delims=0123456789" %%X in ("!_silence_size!") do set "_silence_non_digits=%%X"
if defined _silence_non_digits exit /b 1
if defined _silence_size_factor (
    set /a _silence_max_size_kib=_silence_size*_silence_size_factor
) else (
    set /a _silence_max_size_kib=_silence_size/1024
    if !_silence_size! gtr 0 if !_silence_max_size_kib! equ 0 set /a _silence_max_size_kib=1
)
exit /b 0

rem strip_leading_tokens: _silence_command = the raw command line minus the first
rem _silence_token_count arguments (options and label), split as cmd.exe splits %1 %2...:
rem on spaces, tabs, commas, semicolons and equal signs outside double quotes.
:strip_leading_tokens
set "_silence_double_quote=""
set /a _silence_position=0, _silence_tokens_left=_silence_token_count
set "_silence_command="
if not defined _silence_args exit /b 0
:skip_delimiters
set "_silence_character=!_silence_args:~%_silence_position%,1!"
if not defined _silence_character exit /b 0
set "_silence_is_delimiter="
for %%D in (" " "," ";" "=" "	") do if "!_silence_character!"==%%D set "_silence_is_delimiter=1"
if defined _silence_is_delimiter (
    set /a _silence_position+=1
    goto :skip_delimiters
)
if !_silence_tokens_left! equ 0 (
    set "_silence_command=!_silence_args:~%_silence_position%!"
    exit /b 0
)
set /a _silence_tokens_left-=1
set "_silence_in_quotes="
:token_characters
set "_silence_character=!_silence_args:~%_silence_position%,1!"
if not defined _silence_character exit /b 0
if "!_silence_character!"=="!_silence_double_quote!" (
    if defined _silence_in_quotes (set "_silence_in_quotes=") else set "_silence_in_quotes=1"
    set /a _silence_position+=1
    goto :token_characters
)
if not defined _silence_in_quotes (
    for %%D in (" " "," ";" "=" "	") do if "!_silence_character!"==%%D goto :skip_delimiters
)
set /a _silence_position+=1
goto :token_characters

rem rotate_label_logs: <label>.log becomes <label>.1.log and so on, keeping `keep` of them;
rem a log over max_size is dropped instead; logs of earlier runs (any label) older than
rem max_age days are deleted.
:rotate_label_logs
set "_silence_log_stem=!_silence_log_dir!\!_silence_safe_label!"
if !_silence_value_keep! gtr 0 del "!_silence_log_stem!.!_silence_value_keep!.log" 2>nul
set /a _silence_rotation_index=_silence_value_keep
:rotate_next
if !_silence_rotation_index! leq 1 goto :rotate_current
set /a _silence_previous_index=_silence_rotation_index-1
if exist "!_silence_log_stem!.!_silence_previous_index!.log" move /y "!_silence_log_stem!.!_silence_previous_index!.log" "!_silence_log_stem!.!_silence_rotation_index!.log" >nul
set /a _silence_rotation_index=_silence_previous_index
goto :rotate_next
:rotate_current
rem set /a stops at 2^31: a log of ten digits or more counts as larger than any limit.
if exist "!_silence_log!" (
    set "_silence_is_kept="
    if !_silence_value_keep! gtr 0 set "_silence_is_kept=1"
    if defined _silence_is_kept if !_silence_max_size_kib! gtr 0 (
        for %%F in ("!_silence_log!") do set "_silence_log_bytes=%%~zF"
        if "!_silence_log_bytes:~9!"=="" (
            set /a _silence_log_kib=_silence_log_bytes/1024
        ) else (
            set /a _silence_log_kib=2147483647
        )
        if !_silence_log_kib! gtr !_silence_max_size_kib! set "_silence_is_kept="
    )
    if defined _silence_is_kept (
        move /y "!_silence_log!" "!_silence_log_stem!.1.log" >nul
    ) else (
        del "!_silence_log!" 2>nul
    )
)
if !_silence_value_max_age! gtr 0 (
    for /f "delims=" %%F in ('forfiles /p "!_silence_log_dir!" /m *.log /d -!_silence_value_max_age! /c "cmd /c echo @file" 2^>nul') do (
        echo(%%~F| findstr /r /c:"\.[0-9][0-9]*\.log$" >nul && del "!_silence_log_dir!\%%~F" 2>nul
    )
)
exit /b 0

rem now_in_seconds <variable>: seconds since midnight, from %TIME%.
:now_in_seconds
set "_silence_clock=%TIME: =0%"
for /f "tokens=1-3 delims=:.," %%A in ("!_silence_clock!") do set /a "%~1=(1%%A-100)*3600+(1%%B-100)*60+(1%%C-100)"
exit /b 0

rem print_log_from_line <tail|lines-already-printed>: the log's last `tail` lines, or every
rem line after the first N.
:print_log_from_line
set /a _silence_line_total=0
for /f %%N in ('type "!_silence_log!" ^| find /c /v ""') do set /a _silence_line_total=%%N
if "%~1"=="tail" (
    set /a _silence_skip_lines=_silence_line_total-_silence_value_tail
) else (
    set /a _silence_skip_lines=%~1
)
if !_silence_skip_lines! lss 0 set /a _silence_skip_lines=0
set "_silence_for_options=delims="
if !_silence_skip_lines! gtr 0 set "_silence_for_options=skip=!_silence_skip_lines! delims="
setlocal DisableDelayedExpansion
for /f "%_silence_for_options%" %%L in ('findstr /n "^" "%_silence_log%"') do (
    set "_silence_numbered_line=%%L"
    setlocal EnableDelayedExpansion
    echo(!_silence_numbered_line:*:=!
    endlocal
)
endlocal
set /a _silence_lines_printed=_silence_line_total
exit /b 0

:print_help
setlocal DisableDelayedExpansion
for /f "tokens=* delims=" %%L in ('findstr /b /c:":::" "%~f0"') do (
    set "_silence_help_line=%%L"
    setlocal EnableDelayedExpansion
    echo(!_silence_help_line:~4!
    endlocal
)
exit /b 0

:print_version
echo silence %_silence_version%
exit /b 0

:fail_usage
setlocal EnableDelayedExpansion
echo silence: !_silence_usage_error! 1>&2
echo usage: silence [options] ^<label^> ^<command^> [args...]   (silence --help) 1>&2
exit /b 2

rem --- the watcher: a background copy of this script --------------------------------------
rem It prints a progress line every `every` seconds (or streams the log when verbose) until
rem the run's done marker appears, or until the lock is free after the run started (the
rem main script was stopped), or the run never started within 30 s. Then it removes the
rem run's markers, and writes its own done marker when the main script waits for it.
:run_watcher
setlocal EnableDelayedExpansion
set /a _silence_watch_seconds=0, _silence_lines_printed=0
:watch_loop
ping -n 2 127.0.0.1 >nul
if exist "!_silence_done_marker!" goto :watch_finish
if exist "!_silence_started_marker!" (
    2>nul (9>>"!_silence_lock!" call ) && goto :watch_finish
) else (
    if !_silence_watch_seconds! geq 30 goto :watch_finish
)
set /a _silence_watch_seconds+=1
if defined _silence_is_verbose (
    call :stream_new_log_lines
) else (
    set /a _silence_every_remainder=_silence_watch_seconds %% _silence_value_every
    if !_silence_every_remainder! equ 0 call :print_latest_progress_line
)
goto :watch_loop
:watch_finish
if defined _silence_is_verbose call :print_log_from_line !_silence_lines_printed!
del "!_silence_started_marker!" "!_silence_done_marker!" "!_silence_lock!" 2>nul
if exist "!_silence_waiting_marker!" (
    type nul >"!_silence_watcher_done_marker!"
) else (
    rd "!_silence_run_directory!" 2>nul
)
exit /b 0

rem stream_new_log_lines: print the log's complete lines not printed yet (the last line may
rem still be growing: it waits for the next round or the end).
:stream_new_log_lines
set /a _silence_line_total=0
for /f %%N in ('type "!_silence_log!" ^| find /c /v ""') do set /a _silence_line_total=%%N
set /a _silence_complete_lines=_silence_line_total-1
if !_silence_complete_lines! leq !_silence_lines_printed! exit /b 0
set /a _silence_skip_lines=_silence_lines_printed
set "_silence_for_options=delims="
if !_silence_skip_lines! gtr 0 set "_silence_for_options=skip=!_silence_skip_lines! delims="
set /a _silence_print_count=_silence_complete_lines-_silence_lines_printed
setlocal DisableDelayedExpansion
for /f "%_silence_for_options%" %%L in ('findstr /n "^" "%_silence_log%"') do (
    set "_silence_numbered_line=%%L"
    setlocal EnableDelayedExpansion
    if !_silence_print_count! gtr 0 echo(!_silence_numbered_line:*:=!
    endlocal
    set /a _silence_print_count-=1
)
endlocal
set /a _silence_lines_printed=_silence_complete_lines
exit /b 0

rem print_latest_progress_line: the log's last line holding a percentage or an N/M count (or
rem matching the progress setting, a findstr pattern), else its last non-empty line; cut to
rem 100 characters.
:print_latest_progress_line
set "_silence_progress_line="
if "!_silence_source_progress!"=="default" (
    for /f "delims=" %%L in ('findstr /r /c:"[0-9]%%" /c:"[0-9]/[0-9]" "!_silence_log!" 2^>nul') do set "_silence_progress_line=%%L"
) else (
    for /f "delims=" %%L in ('findstr /r /c:"!_silence_value_progress!" "!_silence_log!" 2^>nul') do set "_silence_progress_line=%%L"
)
if not defined _silence_progress_line (
    for /f "usebackq delims=" %%L in ("!_silence_log!") do set "_silence_progress_line=%%L"
)
if not defined _silence_progress_line set "_silence_progress_line=(no output yet)"
call :now_in_seconds _silence_now_seconds
set /a _silence_elapsed=_silence_now_seconds-_silence_start_seconds
if !_silence_elapsed! lss 0 set /a _silence_elapsed+=86400
if exist "!_silence_done_marker!" exit /b 0
echo(...  !_silence_label! !_silence_elapsed!s: !_silence_progress_line:~0,100!
exit /b 0

rem --- help text, printed by --help ------------------------------------------------------------
::: usage: silence [options] <label> <command> [args...]
:::
::: Run <command> with its output in <log_dir>\<label>.log and print one line:
:::   ok   <label> (12s)
:::   FAIL <label> (exit 1, 66s), full output: <log>      followed by the log's last lines
::: and, while it runs, one progress line every 30 s:
:::   ...  <label> 30s: <the log's latest line holding a percentage or an N/M count>
::: The exit status is the command's; its environment, stdin and working directory are
::: yours. cmd.exe parses the command as if you typed it at a prompt.
:::
::: options (they go before the label; `--` may end them):
:::   --log-dir DIR     where logs go (default {top}\var\tmp; {top} is the git toplevel,
:::                     else the working directory; {project} its basename; ~ is %USERPROFILE%)
:::   --tail N          log lines printed on failure (default 20)
:::   --every SECONDS   seconds between progress lines, 0 for none (default 30)
:::   --progress PAT    findstr pattern picking the progress line (default: a percentage or N/M)
:::   -v, --verbose     stream the output to the terminal as well (default when CI is set)
:::   -q, --quiet       do not stream, even when CI or VERBOSE is set
:::   --keep N          previous runs' logs kept per label: <label>.1.log ... (default 1)
:::   --max-age DAYS    delete previous runs' logs older than this, 0 for never (default 7)
:::   --max-size SIZE   a previous run's log over this size is not kept (default 50M; K, M, G; 0 = no limit)
:::   --config FILE     read this settings file last (also: SILENCE_CONFIG)
:::   --show-config     print every setting, its value and where it came from, then exit
:::   -h, --help        this help
:::   -V, --version     the version
:::
::: Settings come from, lowest first: defaults, %USERPROFILE%\.config\silence\config.toml,
::: <top>\.silence.toml, the --config file, environment variables (SILENCE_LOG_DIR,
::: SILENCE_TAIL, SILENCE_EVERY, SILENCE_PROGRESS, SILENCE_VERBOSE, SILENCE_KEEP,
::: SILENCE_MAX_AGE, SILENCE_MAX_SIZE; the older QUIET_* names and VERBOSE/CI work too),
::: then these options. Exit 2: usage error; 125: silence itself failed.
