@echo off
rem Starts NyoTrades' companion (companion.py) in this window. Closing the window ends it.
rem An update may replace this file while it runs, and cmd reads a batch file bit by bit: so all of it is
rem one block, which cmd reads whole before it runs any of it, and which never goes on to the lines after.
rem Which Python: "python", else "py -3", the first that runs and is 3.9 or newer (a trial run: Windows' own
rem "python" that only opens the Store fails it). It stands in the loop's variable, which is filled in when a line
rem runs; a variable between percent signs would be filled in when the block is read, before the trial run.
rem It is run by "call": a "python" may be a batch file itself (pyenv-win), which without it never comes back here.
rem How the companion ends: 0 is a plain end. 75 is after an update: this file, as it is by now, is started from
rem its beginning, in this window. 3 is a second start while one runs already, or a folder that cannot be written.
rem -1073741510 is Ctrl+C before the companion hears it itself. Any other is an error, a crash's negative code too:
rem then update.py --failed asks whether to bring back the version before, if the new one never came up, and ends
rem with 0 when it did; this file is started from its beginning then too. Else the window waits for a key.
rem An install broken off half way (journal.json) is put back first.
(
    title NyoTrades Companion
    cd /d "%~dp0"
    for %%P in ("python" "py -3") do (
        call %%~P -c "import sys; sys.exit(sys.version_info < (3, 9))" >nul 2>nul && (
            if exist "data\update\journal.json" call %%~P update.py --recover
            call %%~P companion.py --launched %1
            if errorlevel 0 if not errorlevel 1 exit /b
            if errorlevel -1073741510 if not errorlevel -1073741509 exit /b
            if errorlevel 75 if not errorlevel 76 (
                "%~f0" --again
                exit /b
            )
            if errorlevel 3 if not errorlevel 4 (
                pause
                exit /b
            )
            call %%~P update.py --failed
            if errorlevel 0 if not errorlevel 1 (
                "%~f0" --again
                exit /b
            )
            pause
            exit /b
        )
    )
    echo Python 3.9 oder neuer wurde nicht gefunden.
    echo Bitte Python von python.org installieren und dabei "Add python.exe to PATH" ankreuzen.
    echo Danach diese Datei noch einmal doppelt anklicken.
    echo.
    echo Python 3.9 or newer was not found.
    echo Please install Python from python.org and tick "Add python.exe to PATH" while doing so.
    echo Then double-click this file again.
    pause
    exit /b 1
)
