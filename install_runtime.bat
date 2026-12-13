@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0"

set "INSTALLER_VERSION=7"
set "SCRIPT_VERSION=0.10.67"
set "RUNTIME=%LOCALAPPDATA%\JazzyScripts\AutoLayoutRuntime"
set "VENV=%RUNTIME%\venv"
set "SHARED=%LOCALAPPDATA%\JazzyScripts\SharedRuntime"
set "UV_VERSION=0.12.19"
set "UV_DIR=%SHARED%\uv\%UV_VERSION%"
set "UV_STAGE=%SHARED%\uv\%UV_VERSION%.new"
set "INSTALL_LOCK=%SHARED%\install.lock"
set "LOCK_HELD=0"
set "MIGRATED=0"
set "RESTORE_LAUNCHER=0"
set "LEGACY=%RUNTIME%\venv.legacy"
set "UV=%UV_DIR%\uv.exe"
set "PYTHON_DIR=%SHARED%\python"
set "CACHE=%SHARED%\cache"
set "PY=%VENV%\Scripts\python.exe"
set "MODELS=%VENV%\models"
set "PAYLOAD=%~dp0runtime-files"
if not exist "%PAYLOAD%\auto-layout-api.pyw" set "PAYLOAD=%~dp0"

set "PY_VERSION=3.11.16"
set "NUMPY_VERSION=1.26.4"
set "OPENCV_VERSION=4.11.0.86"
set "PYMORPHY_VERSION=2.0.6"
set "PYMORPHY_DICTS_VERSION=2.4.417150.4580142"
set "DAWG_VERSION=0.9.0"
set "RUSSIANNAMES_VERSION=2.0.0"
set "DUCKDB_VERSION=1.4.4"
set "MEDIAPIPE_VERSION=0.10.21"
set "JAX_VERSION=0.4.35"
set "UV_SYSTEM_CERTS=false"
set "BASE_PY=%PYTHON_DIR%\cpython-%PY_VERSION%-windows-x86_64-none\python.exe"

set "UV_SHA256=6dbb02d79e419522f1c500f0adb1cddcff0cda7d59b0d66ea7f5e3b4a1b2f5f0"

set "UV_URL=https://releases.astral.sh/github/uv/releases/download/%UV_VERSION%/uv-x86_64-pc-windows-msvc.zip"
set "UV_URL2=https://github.com/astral-sh/uv/releases/download/%UV_VERSION%/uv-x86_64-pc-windows-msvc.zip"

set "DOWNLOAD_DIR=%RUNTIME%\tmp\install"
set "UV_ZIP_TMP=%DOWNLOAD_DIR%\uv-x86_64-pc-windows-msvc.zip"
set "LAUNCHER_TMP=%VENV%\launcher.vbs.new"
set "VERSION_TMP=%VENV%\runtime_version.txt.new"

set "CURL=%SystemRoot%\System32\curl.exe"
if not exist "%CURL%" set "CURL=curl.exe"
set "TAR=%SystemRoot%\System32\tar.exe"
if not exist "%TAR%" set "TAR=tar.exe"

set "PYTHONUTF8=1"
set "PYTHONIOENCODING=utf-8"
set "UV_PYTHON_INSTALL_DIR=%PYTHON_DIR%"
set "UV_CACHE_DIR=%CACHE%"
set "UV_LINK_MODE=hardlink"
set "UV_NO_CONFIG=1"
set "UV_MANAGED_PYTHON=1"
set "UV_NO_MODIFY_PATH=1"
set "UV_PYTHON_INSTALL_BIN=0"
set "UV_PYTHON_NO_REGISTRY=true"
set "UV_PYTHON_INSTALL_REGISTRY=0"

echo ==============================================
echo Auto Layout - shared Python runtime
echo Script: %SCRIPT_VERSION%
echo Installer revision: %INSTALLER_VERSION%
echo Runtime: %VENV%
echo Shared: %SHARED%
echo CPython: %PY_VERSION% x64 via uv
echo NumPy: %NUMPY_VERSION%
echo OpenCV contrib: %OPENCV_VERSION%
echo MediaPipe: %MEDIAPIPE_VERSION%
echo ==============================================
echo.

call :preflight
if errorlevel 1 goto :blocked

echo Connection mode for Python packages:
echo   [1] Normal secure mode ^(recommended^)
echo   [2] Kaspersky compatibility ^(Windows trusted certificates^)
echo   [3] Cancel
echo.
choice /C 123 /N /M "Choose 1, 2 or 3: "
if errorlevel 3 goto :blocked
if errorlevel 2 set "UV_SYSTEM_CERTS=true"

echo.
echo Preparing runtime folders...
if not exist "%SHARED%" mkdir "%SHARED%" >nul 2>&1
mkdir "%INSTALL_LOCK%" >nul 2>&1
if errorlevel 1 (
    echo [ERROR] SharedRuntime installation lock is occupied or inaccessible.
    echo Close other installers. If an installer was forcibly closed, remove
    echo "%INSTALL_LOCK%" only after all installations have stopped.
    goto :blocked
)
set "LOCK_HELD=1"
if exist "%LEGACY%" (
    echo [ERROR] Previous migration backup exists: "%LEGACY%". Resolve it before retrying.
    goto :blocked
)
call :check_server_not_running
if errorlevel 1 goto :blocked
if not exist "%DOWNLOAD_DIR%" mkdir "%DOWNLOAD_DIR%" >nul 2>&1
if not exist "%DOWNLOAD_DIR%" goto :failed

call :ensure_uv
if errorlevel 1 goto :failed

rem Disable both the legacy launcher and the JSX readiness check before migration.
if exist "%VENV%\launcher.vbs.install-backup" goto :interrupted
if exist "%VENV%\launcher.vbs" (
    ren "%VENV%\launcher.vbs" launcher.vbs.install-backup
    if errorlevel 1 goto :failed
    set "RESTORE_LAUNCHER=1"
)
call :check_server_not_running
if errorlevel 1 goto :failed
call :ensure_python
if errorlevel 1 goto :failed

rem Recheck just before editing this environment (shared bootstrap may take time).
call :check_server_not_running
if errorlevel 1 goto :failed
rem Do not allow a new JSX launch while updating the active environment.
if exist "%VENV%\runtime_version.txt" del /q "%VENV%\runtime_version.txt" >nul 2>&1
if exist "%VENV%\runtime_version.txt" goto :failed

call :ensure_packages
if errorlevel 1 goto :failed

call :ensure_models
if errorlevel 1 goto :failed

"%PY%" "%PAYLOAD%\install_runtime_files.py" "%PAYLOAD%" "%VENV%" "%~f0"
if errorlevel 1 goto :failed

call :create_launcher
if errorlevel 1 goto :failed

call :self_test
if errorlevel 1 goto :failed

> "%VERSION_TMP%" echo %INSTALLER_VERSION%
move /y "%VERSION_TMP%" "%VENV%\runtime_version.txt" >nul 2>&1
if errorlevel 1 (
    echo [ERROR] Cannot write runtime_version.txt.
    goto :failed
)

if exist "%VENV%\launcher.vbs.install-backup" del /q "%VENV%\launcher.vbs.install-backup"
rem The new runtime is committed. Never roll back after deleting old files.
call :remove_legacy
call :cleanup
call :release_lock

echo.
echo ==============================================
echo Installation complete.
echo ==============================================
echo Runtime: %VENV%
echo.
echo Photoshop folder should contain only:
echo   Auto-layout.jsx
echo.
echo Shared Python, package cache and models: %SHARED%
echo Script files and virtual environment: %VENV%
if exist "%LEGACY%" echo [WARN] Old environment could not be fully removed: %LEGACY%
echo.
echo Copy only "Photoshop-files\Auto-layout.jsx" into the
echo Photoshop Presets\Scripts folder, then restart Photoshop.
echo.
pause
exit /b 0

:preflight
if not defined LOCALAPPDATA (
    echo [ERROR] LOCALAPPDATA is not defined.
    exit /b 1
)
if not defined TEMP (
    echo [ERROR] TEMP is not defined.
    exit /b 1
)
if /I "%PROCESSOR_ARCHITECTURE%"=="AMD64" goto :preflight_arch_ok
if /I "%PROCESSOR_ARCHITEW6432%"=="AMD64" goto :preflight_arch_ok
echo [ERROR] This installer requires 64-bit x86 Windows.
exit /b 1
:preflight_arch_ok
where certutil.exe >nul 2>&1
if errorlevel 1 (
    echo [ERROR] certutil.exe is required for SHA-256 verification.
    exit /b 1
)
"%TAR%" --version >nul 2>&1
if errorlevel 1 (
    echo [ERROR] tar.exe was not found. Modern Windows 10/11 includes it.
    exit /b 1
)
if not exist "%PAYLOAD%\auto-layout-api.pyw" (
    echo [ERROR] Missing runtime-files\auto-layout-api.pyw. Extract the complete archive.
    exit /b 1
)
if not exist "%PAYLOAD%\install_runtime_files.py" (
    echo [ERROR] Missing runtime-files\install_runtime_files.py.
    exit /b 1
)
if not exist "%PAYLOAD%\install_shared_runtime.py" exit /b 1
if not exist "%PAYLOAD%\models.json" exit /b 1
if not exist "%PAYLOAD%\stop_server.ps1" (
    echo [ERROR] Missing runtime-files\stop_server.ps1. Extract the complete archive.
    exit /b 1
)
exit /b 0

:ensure_uv
set "UV_OK=0"
if exist "%UV%" (
    "%UV%" --version 2>nul | findstr /B /L /C:"uv %UV_VERSION% " >nul
    if not errorlevel 1 set "UV_OK=1"
)
if "%UV_OK%"=="1" (
    echo Existing uv %UV_VERSION% OK.
    exit /b 0
)

echo.
echo Installing verified uv %UV_VERSION%...
if exist "%UV_STAGE%" rmdir /s /q "%UV_STAGE%" >nul 2>&1
if not exist "%SHARED%\uv" mkdir "%SHARED%\uv"
mkdir "%UV_STAGE%" >nul 2>&1
if not exist "%UV_STAGE%" (
    echo [ERROR] Cannot create temporary uv folder.
    exit /b 1
)

rem Reuse uv from a trusted previous local installation, if the version matches.
call :seed_uv "%VENV%\uv\uv.exe"
if not errorlevel 1 goto :activate_uv
call :seed_uv "%RUNTIME%\uv\uv.exe"
if not errorlevel 1 goto :activate_uv

call :download_verified "%UV_URL%" "%UV_URL2%" "%UV_ZIP_TMP%" "%UV_SHA256%" "uv"
if errorlevel 1 exit /b 1

"%TAR%" -xf "%UV_ZIP_TMP%" -C "%UV_STAGE%"
if errorlevel 1 (
    echo [ERROR] Failed to extract uv archive.
    exit /b 1
)
if not exist "%UV_STAGE%\uv.exe" (
    echo [ERROR] uv.exe was not found after extraction.
    exit /b 1
)
"%UV_STAGE%\uv.exe" --version 2>nul | findstr /B /L /C:"uv %UV_VERSION% " >nul
if errorlevel 1 (
    echo [ERROR] Extracted uv has an unexpected version.
    exit /b 1
)
:activate_uv
if exist "%UV_DIR%" (
    echo [ERROR] Shared uv version folder exists but is invalid.
    echo Repair or rename that folder when no installers are running.
    exit /b 1
)
move "%UV_STAGE%" "%UV_DIR%" >nul 2>&1
if errorlevel 1 (
    echo [ERROR] Cannot activate the new uv folder.
    exit /b 1
)
if not exist "%UV%" (
    echo [ERROR] uv.exe is missing after installation.
    exit /b 1
)
exit /b 0

:seed_uv
if not exist "%~1" exit /b 1
"%~1" --version 2>nul | findstr /B /L /C:"uv %UV_VERSION% " >nul
if errorlevel 1 exit /b 1
copy /b /y "%~1" "%UV_STAGE%\uv.exe" >nul 2>&1
if errorlevel 1 exit /b 1
"%UV_STAGE%\uv.exe" --version 2>nul | findstr /B /L /C:"uv %UV_VERSION% " >nul
if errorlevel 1 exit /b 1
echo Reusing installed uv %UV_VERSION%.
exit /b 0

:ensure_python
if exist "%PY%" if exist "%VENV%\Scripts\pythonw.exe" (
    call :validate_python
    if not errorlevel 1 (
        echo Existing shared Python and private venv OK.
        exit /b 0
    )
)
echo Ensuring shared CPython %PY_VERSION%...
"%UV%" python install %PY_VERSION% --managed-python --no-bin
if errorlevel 1 (
    echo [ERROR] uv could not install shared CPython %PY_VERSION%.
    exit /b 1
)
if not exist "%BASE_PY%" (
    echo [ERROR] Expected managed Python was not found: "%BASE_PY%".
    exit /b 1
)
"%BASE_PY%" -c "import sys,struct; assert sys.version_info[:3]==(3,11,16) and struct.calcsize('P')==8"
if errorlevel 1 exit /b 1

call :check_server_not_running
if errorlevel 1 exit /b 1

rem Build a fresh venv at its FINAL path; never relocate an installed venv.
rem Keep the old venv only during migration, for model reuse and failure rollback.
if exist "%VENV%" (
    "%BASE_PY%" -c "from pathlib import Path; import sys; assert not Path(sys.argv[1]).resolve().is_relative_to(Path(sys.argv[2]).resolve()), 'Extract installer outside venv'" "%~f0" "%VENV%"
    if errorlevel 1 exit /b 1
    if /I "%~dp0"=="%VENV%\" (
        echo [ERROR] Run the installer from an extracted archive, outside venv.
        exit /b 1
    )
    if exist "%LEGACY%" (
        echo [ERROR] A legacy backup already exists. Do not overwrite it.
        echo Check the current venv or rename the old backup before retrying.
        exit /b 1
    )
    move "%VENV%" "%LEGACY%" >nul 2>&1
    if errorlevel 1 exit /b 1
    set "MIGRATED=1"
)
"%UV%" venv "%VENV%" --python "%BASE_PY%" --managed-python
if errorlevel 1 exit /b 1
if not exist "%VENV%\Scripts\pythonw.exe" exit /b 1
call :validate_python
exit /b %errorlevel%

:validate_python
"%PY%" -c "import sys,struct,os; p=os.path.normcase(os.path.realpath(sys.base_prefix)); root=os.path.normcase(os.path.realpath(sys.argv[1])); v=os.path.normcase(os.path.realpath(sys.argv[2])); ok=(sys.version_info[:3]==(3,11,16) and struct.calcsize('P')==8 and os.path.commonpath([p,root])==root and os.path.normcase(os.path.realpath(sys.prefix))==v and p!=v and 'include-system-site-packages = false' in open(os.path.join(v,'pyvenv.cfg'),encoding='utf-8').read().lower()); raise SystemExit(0 if ok else 1)" "%PYTHON_DIR%" "%VENV%" >nul 2>&1
exit /b %errorlevel%

:check_server_not_running
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PAYLOAD%\stop_server.ps1" -Runtime "%RUNTIME%"
if errorlevel 1 (
    echo No runtime files were updated.
    exit /b 1
)
exit /b 0

:ensure_packages
"%PY%" -c "import importlib.metadata as m,sys; import numpy,cv2,pymorphy3,mediapipe,russiannames,duckdb; ok=(m.version('russiannames')=='%RUSSIANNAMES_VERSION%' and m.version('duckdb')=='%DUCKDB_VERSION%' and m.version('numpy')=='%NUMPY_VERSION%' and m.version('opencv-contrib-python')=='%OPENCV_VERSION%' and m.version('pymorphy3')=='%PYMORPHY_VERSION%' and m.version('pymorphy3-dicts-ru')=='%PYMORPHY_DICTS_VERSION%' and m.version('dawg2-python')=='%DAWG_VERSION%' and m.version('mediapipe')=='%MEDIAPIPE_VERSION%' and m.version('jax')=='%JAX_VERSION%' and m.version('jaxlib')=='%JAX_VERSION%' and hasattr(cv2,'FaceDetectorYN') and hasattr(cv2,'dnn')); raise SystemExit(0 if ok else 1)" >nul 2>&1
if not errorlevel 1 (
    echo Existing Python packages OK.
    "%UV%" pip check --python "%PY%"
    if not errorlevel 1 exit /b 0
    echo Existing environment has dependency problems; repairing it...
)

:install_packages
echo.
echo Installing pinned packages into the private venv...
"%UV%" pip install --python "%PY%" --upgrade --no-build "numpy==%NUMPY_VERSION%" "opencv-contrib-python==%OPENCV_VERSION%" "pillow>=10.3" "pymorphy3==%PYMORPHY_VERSION%" "pymorphy3-dicts-ru==%PYMORPHY_DICTS_VERSION%" "dawg2-python==%DAWG_VERSION%" "mediapipe==%MEDIAPIPE_VERSION%" "jax==%JAX_VERSION%" "jaxlib==%JAX_VERSION%" "russiannames==%RUSSIANNAMES_VERSION%" "duckdb==%DUCKDB_VERSION%"
if errorlevel 1 exit /b 1

"%UV%" pip check --python "%PY%"
if errorlevel 1 (
    echo [ERROR] Installed Python packages have dependency conflicts.
    exit /b 1
)
"%PY%" -c "import importlib.metadata as m,numpy,cv2,pymorphy3; a=pymorphy3.MorphAnalyzer(lang='ru'); assert a.parse('Иван'); assert hasattr(cv2,'FaceDetectorYN') and hasattr(cv2,'dnn'); print('Python packages: NumPy',numpy.__version__,'| OpenCV',cv2.__version__,'| pymorphy3',m.version('pymorphy3'))"
if errorlevel 1 (
    echo [ERROR] Python package validation failed.
    exit /b 1
)
exit /b 0

:ensure_models
"%PY%" "%PAYLOAD%\install_shared_runtime.py" --shared "%SHARED%" --local "%MODELS%" --manifest "%PAYLOAD%\models.json" --legacy "%LEGACY%\models" --legacy "%RUNTIME%\models" --curl "%CURL%"
exit /b %errorlevel%

:create_launcher
echo.
echo Creating runtime launcher...
del /f /q "%LAUNCHER_TMP%" >nul 2>&1
> "%LAUNCHER_TMP%" echo Option Explicit
>>"%LAUNCHER_TMP%" echo Dim sh, fso, root, py, server, cmd
>>"%LAUNCHER_TMP%" echo Set sh = CreateObject("WScript.Shell")
>>"%LAUNCHER_TMP%" echo Set fso = CreateObject("Scripting.FileSystemObject")
>>"%LAUNCHER_TMP%" echo root = fso.GetParentFolderName(WScript.ScriptFullName)
>>"%LAUNCHER_TMP%" echo py = root ^& "\Scripts\pythonw.exe"
>>"%LAUNCHER_TMP%" echo server = root ^& "\auto-layout-api.pyw"
>>"%LAUNCHER_TMP%" echo If Not fso.FileExists(root ^& "\runtime_version.txt") Then WScript.Quit 5
>>"%LAUNCHER_TMP%" echo If Not fso.FileExists(py) Then WScript.Quit 3
>>"%LAUNCHER_TMP%" echo If Not fso.FileExists(server) Then WScript.Quit 4
>>"%LAUNCHER_TMP%" echo sh.CurrentDirectory = root
>>"%LAUNCHER_TMP%" echo sh.Environment("PROCESS")("PYTHONUTF8") = "1"
>>"%LAUNCHER_TMP%" echo sh.Environment("PROCESS")("PYTHONIOENCODING") = "utf-8"
>>"%LAUNCHER_TMP%" echo cmd = Chr(34) ^& py ^& Chr(34) ^& " " ^& Chr(34) ^& server ^& Chr(34)
>>"%LAUNCHER_TMP%" echo sh.Run cmd, 0, False
>>"%LAUNCHER_TMP%" echo WScript.Quit 0
if not exist "%LAUNCHER_TMP%" (
    echo [ERROR] Temporary launcher was not created.
    exit /b 1
)
move /y "%LAUNCHER_TMP%" "%VENV%\launcher.vbs" >nul 2>&1
if errorlevel 1 (
    echo [ERROR] launcher.vbs could not be activated.
    exit /b 1
)
exit /b 0

:self_test
if not exist "%VENV%\launcher.vbs" exit /b 1
"%PY%" "%VENV%\auto-layout-api.pyw" --self-test
exit /b %errorlevel%

:download_verified
set "DV_URL1=%~1"
set "DV_URL2=%~2"
set "DV_OUT=%~3"
set "DV_HASH=%~4"
set "DV_NAME=%~5"
del /f /q "%DV_OUT%" >nul 2>&1
call :download_one "%DV_URL1%" "%DV_OUT%"
if not errorlevel 1 (
    call :verify_hash "%DV_OUT%" "%DV_HASH%"
    if not errorlevel 1 exit /b 0
    echo [WARN] %DV_NAME% downloaded from primary source but failed SHA-256 verification.
)
del /f /q "%DV_OUT%" >nul 2>&1
if not "%DV_URL2%"=="" (
    echo Trying fallback source for %DV_NAME%...
    call :download_one "%DV_URL2%" "%DV_OUT%"
    if not errorlevel 1 (
        call :verify_hash "%DV_OUT%" "%DV_HASH%"
        if not errorlevel 1 exit /b 0
        echo [WARN] %DV_NAME% downloaded from fallback source but failed SHA-256 verification.
    )
)
del /f /q "%DV_OUT%" >nul 2>&1
echo [ERROR] Failed to download a verified copy of %DV_NAME%.
exit /b 1

:download_one
set "DO_URL=%~1"
set "DO_OUT=%~2"
"%CURL%" --version >nul 2>&1
if not errorlevel 1 (
    "%CURL%" -L --fail --silent --show-error --retry 4 --connect-timeout 20 --max-time 600 --output "%DO_OUT%" "%DO_URL%"
    if not errorlevel 1 exit /b 0
    del /f /q "%DO_OUT%" >nul 2>&1
)
rem certutil is a fallback for Windows installations without curl.
certutil -urlcache -split -f "%DO_URL%" "%DO_OUT%" >nul 2>&1
if errorlevel 1 exit /b 1
if not exist "%DO_OUT%" exit /b 1
exit /b 0

:verify_hash
if not exist "%~1" exit /b 1
setlocal EnableDelayedExpansion
set "VH_ACTUAL="
for /f "skip=1 tokens=* delims=" %%H in ('certutil -hashfile "%~1" SHA256 2^>nul') do if not defined VH_ACTUAL set "VH_ACTUAL=%%H"
set "VH_ACTUAL=!VH_ACTUAL: =!"
if /I "!VH_ACTUAL!"=="%~2" (
    endlocal & exit /b 0
)
endlocal & exit /b 1

:remove_legacy
if not "%MIGRATED%"=="1" exit /b 0
if not exist "%LEGACY%" exit /b 0
echo Removing old environment...
rem Do not follow a reparse point at the root or delete the installer source.
"%BASE_PY%" -c "import os,sys,stat,shutil; p=os.path.abspath(sys.argv[1]); source=os.path.normcase(os.path.realpath(sys.argv[2])); root=os.path.normcase(os.path.realpath(p)); assert not (os.lstat(p).st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT), 'Legacy root is a reparse point'; assert not (source==root or source.startswith(root+os.sep)), 'Installer is inside the old environment'; shutil.rmtree(p)" "%LEGACY%" "%~f0"
if errorlevel 1 (
    echo [WARN] Could not fully remove the old environment. The new runtime is installed.
    exit /b 0
)
echo Old environment removed.
exit /b 0

:cleanup
if exist "%UV_STAGE%" rmdir /s /q "%UV_STAGE%" >nul 2>&1
if exist "%UV_ZIP_TMP%" del /f /q "%UV_ZIP_TMP%" >nul 2>&1
if exist "%LAUNCHER_TMP%" del /f /q "%LAUNCHER_TMP%" >nul 2>&1
if exist "%VERSION_TMP%" del /f /q "%VERSION_TMP%" >nul 2>&1
if exist "%DOWNLOAD_DIR%" rmdir "%DOWNLOAD_DIR%" >nul 2>&1
exit /b 0

:release_lock
if "%LOCK_HELD%"=="1" rmdir "%INSTALL_LOCK%" >nul 2>&1
set "LOCK_HELD=0"
exit /b 0

:rollback
if not "%MIGRATED%"=="1" exit /b 0
rem Only the new, incomplete environment is moved aside. Never erase the old one.
set "FAILED_VENV=%RUNTIME%\venv.failed.%RANDOM%.%RANDOM%"
if exist "%VENV%" (
    move "%VENV%" "%FAILED_VENV%" >nul 2>&1
    if errorlevel 1 goto :rollback_error
)
move "%LEGACY%" "%VENV%" >nul 2>&1
if errorlevel 1 goto :rollback_error
echo Previous environment restored.
exit /b 0
:rollback_error
echo [ERROR] Automatic rollback failed. Previous files are preserved at "%LEGACY%".
echo Restore that folder to "%VENV%" after stopping all AutoLayout processes.
exit /b 1

:interrupted
echo [ERROR] Interrupted update. With all installers stopped, restore launcher.vbs.install-backup to launcher.vbs before retrying.
goto :blocked

:failed
call :cleanup
call :rollback
if "%RESTORE_LAUNCHER%"=="1" if exist "%VENV%\launcher.vbs.install-backup" move /y "%VENV%\launcher.vbs.install-backup" "%VENV%\launcher.vbs" >nul
:blocked
call :release_lock
echo.
echo ==============================================
echo Installation failed or was cancelled.
echo ==============================================
echo Shared cache and existing verified models are retained.
echo If the server is busy, finish the operation and retry.
echo For Kaspersky HTTPS issues, use connection mode 2 (Windows trusted certificates).
echo.
pause
exit /b 1
