@echo off
setlocal enabledelayedexpansion
rem SNESNext (KS3): builds the core in a fresh Vivado, then copies the
rem bitstream to any Next SD card it finds (a drive with TBBLUE.FW), into
rem \machines\snes (made if missing, with its core.cfg and core.nxi).
rem Made by Claude for Mike's Retro Port Lab builds.
cd /d "%~dp0vivado"

rem ---- find Vivado (PATH first, then the usual install folders)
set VIV=
where vivado.bat >nul 2>&1 && set VIV=vivado
if not defined VIV for /d %%D in (D:\AMDDesignTools\* C:\AMDDesignTools\* E:\AMDDesignTools\* C:\Xilinx\Vivado\* D:\Xilinx\Vivado\* C:\Xilinx\* D:\Xilinx\*) do (
	if exist "%%D\Vivado\bin\vivado.bat" set "VIV=%%D\Vivado\bin\vivado.bat"
	if exist "%%D\bin\vivado.bat" set "VIV=%%D\bin\vivado.bat"
)
if not defined VIV (
	echo Vivado not found. Run this from a Vivado command prompt, or add its bin folder to PATH.
	pause & exit /b 1
)
echo Vivado: !VIV!
set FAILED=

echo.
echo ===== SNES =====
if exist "build\snesnext.bit" del "build\snesnext.bit"
call "!VIV!" -mode batch -nojournal -nolog -source build.tcl
if not exist "build\snesnext.bit" ( echo *** SNES FAILED *** & set "FAILED=!FAILED! SNES" )

echo.
echo ===== copying to SD cards =====
set FOUND=
for %%L in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do if exist "%%L:\TBBLUE.FW" (
	set FOUND=1
	echo SD card on %%L:
	if exist "build\snesnext.bit" (
		if not exist "%%L:\machines\snes\" mkdir "%%L:\machines\snes"
		copy /y "build\snesnext.bit" "%%L:\machines\snes\core3.bit" >nul && echo   machines\snes\core3.bit
		if not exist "%%L:\machines\snes\core.cfg" copy /y "..\sdcard\machines\snes\core.cfg" "%%L:\machines\snes\" >nul
		if not exist "%%L:\machines\snes\core.nxi" copy /y "..\sdcard\machines\snes\core.nxi" "%%L:\machines\snes\" >nul
		if not exist "%%L:\snes\" mkdir "%%L:\snes"
	)
)
if not defined FOUND echo No Next SD card found: copy vivado\build\snesnext.bit to \machines\snes\core3.bit by hand.
echo.
if defined FAILED ( echo FAILED:!FAILED!  -- tell Claude, and send vivado\build\ reports if asked ) else echo Build OK.
pause
