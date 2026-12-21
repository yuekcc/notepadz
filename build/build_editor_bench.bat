@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul
cl /nologo /O2 /MT /utf-8 /I Z:\playground\CUI-1.5.0\include Z:\projects\edit-cui\proto\cui_editor_bench.c Z:\projects\edit-cui\build\cui_msvc\cui.lib user32.lib gdi32.lib opengl32.lib shell32.lib imm32.lib dwmapi.lib comdlg32.lib ole32.lib advapi32.lib psapi.lib /Fe:Z:\projects\edit-cui\build\cui_editor_bench.exe /Fo:Z:\projects\edit-cui\build\cui_editor_bench.obj
