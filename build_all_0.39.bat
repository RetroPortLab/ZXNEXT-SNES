@echo off
setlocal enabledelayedexpansion
rem NEXTSNES (KS3): builds the core in a fresh Vivado, then copies the
rem bitstream to any Next SD card it finds (a drive with TBBLUE.FW), into
rem \machines\snes (made if missing, with its core.cfg and core.nxi).
rem This file is named for the version (build_all_0.39.bat now) and is renamed
rem with every one.
rem It also makes a release named after the version in ..\VERSION (0.39: the
rem one place it is written): release\NEXTSNES_0.39\ (the files as they go
rem on the SD card) and release\ZXNEXT-SNES v0.39.zip.  Since 0.39 the
rem version is in the core's .bit header too (TBBLUE.FW 1.48 offers a newer
rem core on the card as an update); corever checks it before anything is
rem copied (NextCores\tools_misc\corever).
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

rem ---- the release name: ..\VERSION (0.39 -> NEXTSNES_0.39, ZXNEXT-SNES v0.39.zip)
set VER=
set /p VER=<"..\VERSION"
if not defined VER ( echo No VERSION file in the core's folder. & pause & exit /b 1 )
set "VER=!VER: =!"
set "REL=NEXTSNES_!VER!"
set "ZIP=ZXNEXT-SNES v!VER!.zip"
set "CVDIR=%~dp0..\..\tools_misc\corever"
echo Release: !REL!  (!ZIP!)
set FAILED=

echo.
echo ===== SNES =====
if exist "build\snesnext.bit" del "build\snesnext.bit"
call "!VIV!" -mode batch -nojournal -nolog -source build.tcl
if not exist "build\snesnext.bit" ( echo *** SNES FAILED *** & set "FAILED=!FAILED! SNES" )

rem ---- (0.39) corever must read the version back from the .bit; if not, the
rem file goes nowhere
if exist "build\snesnext.bit" (
	set SHOWN=
	if exist "build\version.txt" set /p SHOWN=<"build\version.txt"
	call "!CVDIR!\check_version.bat" "build\snesnext.bit" "!SHOWN!"
	if errorlevel 1 (
		echo *** VERSION CHECK FAILED: nothing copied ***
		set "FAILED=!FAILED! version"
		move /y "build\snesnext.bit" "build\snesnext_badversion.bit" >nul
	)
)

if exist "build\snesnext.bit" (
	echo.
	echo ===== release\!REL! =====
	if not exist "..\release\!REL!\machines\snes\" mkdir "..\release\!REL!\machines\snes"
	if not exist "..\release\!REL!\snes\" mkdir "..\release\!REL!\snes"
	copy /y "build\snesnext.bit" "..\release\!REL!\machines\snes\core3.bit" >nul
	copy /y "..\sdcard\machines\snes\core.cfg" "..\release\!REL!\machines\snes\" >nul
	copy /y "..\sdcard\machines\snes\core.nxi" "..\release\!REL!\machines\snes\" >nul
	copy /y "..\sdcard\snes\readme.txt" "..\release\!REL!\snes\" >nul
	copy /y "..\README.md" "..\release\!REL!\" >nul
	if exist "..\release\!ZIP!" del "..\release\!ZIP!"
	powershell -NoProfile -Command "Compress-Archive -Path '..\release\!REL!\*' -DestinationPath '..\release\!ZIP!' -Force" && echo   release\!ZIP!
	rem (the next build's VERSION must not be lower than this)
	>"..\release\last_version.txt" echo !VER!
)

echo.
echo ===== copying to SD cards =====
set FOUND=
for %%L in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do if exist "%%L:\TBBLUE.FW" (
	set FOUND=1
	echo SD card on %%L:
	if exist "build\snesnext.bit" (
		if not exist "%%L:\machines\snes\" mkdir "%%L:\machines\snes"
		copy /y "build\snesnext.bit" "%%L:\machines\snes\core3.bit" >nul && echo   machines\snes\core3.bit
		copy /y "..\sdcard\machines\snes\core.cfg" "%%L:\machines\snes\" >nul
		if not exist "%%L:\machines\snes\core.nxi" copy /y "..\sdcard\machines\snes\core.nxi" "%%L:\machines\snes\" >nul
		if not exist "%%L:\snes\" mkdir "%%L:\snes"
	)
)
if not defined FOUND echo No Next SD card found: copy vivado\build\snesnext.bit to \machines\snes\core3.bit by hand.
echo.
if defined FAILED ( echo FAILED:!FAILED!  -- tell Claude, and send vivado\build\ reports if asked ) else echo Build OK: !REL!
pause
