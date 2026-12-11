@echo off
chcp 65001 > nul
rem PNC - android 폴더를 내 PC 의 Flutter 로 다시 만들기 (Gradle 오류가 날 때만)
cd /d "%~dp0"
set "FLUTTER_BIN="
for %%I in (flutter.bat) do if not "%%~$PATH:I"=="" set "FLUTTER_BIN=%%~dp$PATH:I"
if not defined FLUTTER_BIN if exist "C:\flutter\bin\flutter.bat" set "FLUTTER_BIN=C:\flutter\bin\"
if not defined FLUTTER_BIN if exist "C:\src\flutter\bin\flutter.bat" set "FLUTTER_BIN=C:\src\flutter\bin\"
if not defined FLUTTER_BIN if exist "%USERPROFILE%\flutter\bin\flutter.bat" set "FLUTTER_BIN=%USERPROFILE%\flutter\bin\"
if not defined FLUTTER_BIN if exist "%USERPROFILE%\dev\flutter\bin\flutter.bat" set "FLUTTER_BIN=%USERPROFILE%\dev\flutter\bin\"
if not defined FLUTTER_BIN if exist "%LOCALAPPDATA%\flutter\bin\flutter.bat" set "FLUTTER_BIN=%LOCALAPPDATA%\flutter\bin\"
if not defined FLUTTER_BIN (
  echo [PNC] Flutter 를 찾지 못했습니다.
  echo       Android Studio 의 File - Settings - Languages and Frameworks - Flutter 에 적힌 Flutter SDK 경로를 확인하고,
  echo       그 경로의 bin 폴더에서 dart tool\setup_android.dart --force 를 실행해 주세요.
  pause
  exit /b 1
)
echo [PNC] Flutter: %FLUTTER_BIN%
call "%FLUTTER_BIN%dart.bat" tool\setup_android.dart --force
echo.
echo [PNC] 끝났습니다. Android Studio 로 돌아가 "PNC 앱" 을 실행하세요.
pause
