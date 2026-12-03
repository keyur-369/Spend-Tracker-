@echo off
echo [1/4] Creating Android project files...
call flutter create --platforms=android --project-name spend_tracker .
if exist test\widget_test.dart del test\widget_test.dart

echo [2/4] Adding SMS permissions to AndroidManifest.xml...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0patch_manifest.ps1"

echo [3/4] Getting packages...
call flutter pub get

echo [4/4] Done.
echo Connect your Android phone (USB debugging ON) and run:  flutter run
pause
