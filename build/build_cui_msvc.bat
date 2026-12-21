@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
if errorlevel 1 exit /b 1
cmake -S Z:/playground/CUI-1.5.0 -B Z:/projects/edit-cui/build/cui_msvc -G Ninja -DCMAKE_C_COMPILER=cl -DCMAKE_BUILD_TYPE=Release "-DCMAKE_C_FLAGS_RELEASE=/MT /O2 /Ob2 /DNDEBUG" -DCUI_BUILD_EXAMPLES=OFF -DCUI_BUILD_TESTS=OFF -DCUI_PLATFORM=win32
if errorlevel 1 exit /b 1
cmake --build Z:/projects/edit-cui/build/cui_msvc -j 8
