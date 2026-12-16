@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul
echo 地渊珠宝匠快捷助手 / Abyssal Lapidary QoL
if not exist "%~dp0files\Install.ps1" (
    echo 安装失败。找不到安装文件，请先完整解压压缩包。
    echo Installation failed. Extract the entire ZIP before running the installer.
    pause
    exit /b 1
)
set "LQ_TARGET=%~1"
echo.
echo 选择模组语言 / Choose the in-game mod language
echo   [1] 跟随游戏 / Match the game
echo   [2] 简体中文
echo   [3] English
echo.
set "LQ_LANGUAGE=1"
set /p "LQ_LANGUAGE=输入数字后按回车 / Enter 1, 2 or 3 [1] > "
echo.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -File "%~dp0files\Install.ps1"
if not "%errorlevel%"=="0" (
    echo 安装失败。请查看上方错误。若系统不允许运行脚本，请按使用说明手动安装。
    echo Installation failed. See the error above or the included manual installation instructions.
    pause
    exit /b 1
)
echo 安装成功。现在可以启动游戏了。
echo Installation successful. You can start the game now.
pause
exit /b 0
