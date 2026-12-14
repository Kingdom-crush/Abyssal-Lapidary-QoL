@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul
echo 正在安装地渊珠宝匠快捷助手，请稍候...
if not exist "%~dp0files\Install.ps1" (
    echo 安装失败。找不到安装文件，请先完整解压压缩包。
    pause
    exit /b 1
)
set "LQ_TARGET=%~1"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -File "%~dp0files\Install.ps1"
if not "%errorlevel%"=="0" (
    echo 安装失败。请查看上方错误。若系统不允许运行脚本，请按使用说明手动安装。
    pause
    exit /b 1
)
echo 安装成功。现在可以启动游戏了。
pause
exit /b 0


