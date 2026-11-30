@echo off
rem ==================================================================
rem  wechat-multi.bat  ——  Windows 10 / 11 电脑微信一键多开
rem  （中文注释版；文件必须保存为 GBK(936) + CRLF，脚本内 chcp 936）
rem  ------------------------------------------------------------------
rem  用法：
rem     双击                       补足到 N 个窗口（默认 2 个）
rem     wechat-multi.bat 4         补足到 4 个窗口
rem     wechat-multi.bat 4 /force  不看已有窗口，直接再硬开 4 个
rem     wechat-multi.bat 4 /noarrange  开 4 个，但不自动平铺
rem     wechat-multi.bat /test     只显示检测结果，不启动（可跟数量：/test 4）
rem     把 Weixin.exe 拖到本文件上  顺便指定程序路径
rem  也为方便双击保留了中文名 微信多开.bat，它只是转发到本文件。
rem  ------------------------------------------------------------------
rem  可调参数（都在下面这几行，改数字即可）：
rem     N        目标窗口【总数】。注意是总数不是增量：
rem              N=2 且已经开着 1 个时，只会再补 1 个，最终 2 个
rem     COLS     平铺时每行至少几个窗口。2=左右两列，1=竖向一列，3=一行三个
rem              注意：这是下限。窗口尺寸固定，按这个数排如果会上下叠住，
rem              脚本会自动增大每行个数（例如 4 个窗口自动排成一行 4 个）
rem     GAP      平铺时窗口之间的间距（像素）。32 比较接近系统默认观感
rem              想要贴更紧改 16，想更透气改 48
rem     ARRANGE  1=启动后自动平铺窗口，0=不平铺（多个登录框会叠在一起）
rem     CASCADE  屏幕塞不下时，多出来的窗口错位叠放的偏移量（像素）。默认 40
rem              太小会看不出是一叠，太大容易跑出屏幕
rem     ARRANGE_MAX   参与排列的窗口上限，0=不限制（推荐 0，容量由脚本自己算）
rem     ARRANGE_WAIT  最多等几秒让窗口画出来，机器慢就调大
rem ==================================================================
set "N=2"
set "COLS=2"
set "GAP=32"
set "CASCADE=40"
set "ARRANGE=1"
set "ARRANGE_MAX=0"
set "ARRANGE_WAIT=12"

setlocal EnableExtensions EnableDelayedExpansion
rem 切到 936：本文件是 GBK，只有 936 才能正确显示中文、显住行内的变量；
rem 改成 65001 会让后续某些行被从汉字中间截断，报“不是内部或外部命令”（已实测）。
chcp 936 >nul
title 微信多开启动器
color 0F

set "EXE="
set "PROC=Weixin"
set "FORCE=0"
set "TESTMODE=0"

rem ==================== 1. 参数解析 ====================
if "%~1"=="" goto :detect
if /i "%~1"=="/test" goto :argtest
if /i "%~x1"==".exe" goto :argpath

call :num "%~1"
if errorlevel 1 goto :badarg
if /i "%~2"=="/force" set "FORCE=1"
if /i "%~2"=="/noarrange" set "ARRANGE=0"
goto :detect

:argtest
set "TESTMODE=1"
if not "%~2"=="" (
    call :num "%~2"
    if errorlevel 1 goto :badarg
)
goto :detect

:argpath
set "EXE=%~f1"
if not "%~2"=="" (
    call :num "%~2"
    if errorlevel 1 goto :badarg
)
goto :prepare

:badarg
echo.
echo   [错误] 数量参数无效，只接受大于 0 的整数。
echo.
echo   用法：  wechat-multi.bat [数量] [/force^|/noarrange]
echo   不带参数：默认 %N% 个
echo   带数量  ：补足到该数量，例如 wechat-multi.bat 4
echo   /force  ：不看已有窗口，再硬开 N 个
echo   /noarrange ：开完不自动平铺
echo.
pause
exit /b 1

rem ==================== 2. 自动查找微信主程序 ====================
:detect
if defined EXE goto :prepare
if exist "C:\Program Files\Tencent\Weixin\Weixin.exe" set "EXE=C:\Program Files\Tencent\Weixin\Weixin.exe"
if not defined EXE if exist "C:\Program Files (x86)\Tencent\Weixin\Weixin.exe" set "EXE=C:\Program Files (x86)\Tencent\Weixin\Weixin.exe"
if not defined EXE if exist "C:\Program Files\Tencent\WeChat\WeChat.exe" set "EXE=C:\Program Files\Tencent\WeChat\WeChat.exe"
if not defined EXE if exist "C:\Program Files (x86)\Tencent\WeChat\WeChat.exe" set "EXE=C:\Program Files (x86)\Tencent\WeChat\WeChat.exe"
if not defined EXE if exist "%LOCALAPPDATA%\Tencent\Weixin\Weixin.exe" set "EXE=%LOCALAPPDATA%\Tencent\Weixin\Weixin.exe"
if not defined EXE if exist "%LOCALAPPDATA%\Tencent\WeChat\WeChat.exe" set "EXE=%LOCALAPPDATA%\Tencent\WeChat\WeChat.exe"
if defined EXE goto :prepare

cls
echo.
echo   没有自动找到微信主程序。两种办法：
echo.
echo   1)  把 Weixin.exe 直接拖到本 bat 文件上松开，自动用这个路径
echo   2)  直接把完整路径粘贴在下面，然后回车
echo.
echo   常见路径示例：C:\Program Files\Tencent\Weixin\Weixin.exe
echo.
set /p "EXE=  请输入路径: "
set EXE=%EXE:"=%
if not exist "%EXE%" (
    echo.
    echo   [错误] 路径无效：%EXE%
    pause
    exit /b 1
)

rem ==================== 3. 统计当前窗口 ====================
:prepare
for %%F in ("%EXE%") do set "PROC=%%~nF"
call :countwin

if "%TESTMODE%"=="1" goto :testout

set /a NEED=%N%-%WCNT%
if %FORCE%==1 set /a NEED=%N%
if %NEED% LEQ 0 goto :enough

rem ==================== 4. 启动 ====================
cls
echo.
echo   ==========================================
echo    微信路径：%EXE%
echo    当前窗口：%WCNT% 个
echo    目标总数：%N% 个
echo    本次新开：%NEED% 个
echo    自动平铺：%ARRANGE%  ^(1=开，0=关，每行 %COLS% 个，间距 %GAP%px，叠放步进 %CASCADE%px^)
echo   ==========================================
echo.
echo   正在启动，请稍等 ...
for /l %%i in (1,1,%NEED%) do start "" "%EXE%"
rem 等约 3 秒：用 ping 代替 timeout，被脚本调用或输入重定向时也不会报错
ping -n 4 127.0.0.1 >nul

rem ---- 自动平铺：调用同目录的 arrange-windows.ps1，参数见该文件开头 ----
if "%ARRANGE%"=="1" (
    if exist "%~dp0arrange-windows.ps1" (
        echo   正在排列窗口 ...
        powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0arrange-windows.ps1" -ProcessName %PROC% -Columns %COLS% -Gap %GAP% -CascadeStep %CASCADE% -WaitSec %ARRANGE_WAIT% -MaxWindows %ARRANGE_MAX%
    ) else (
        echo   [跳过] 同目录没找到 arrange-windows.ps1，窗口不自动排列。
    )
)

call :countwin
echo.
echo   ------------------------------------------
echo    现在共 %WCNT% 个微信窗口
echo   ------------------------------------------
if %WCNT% GEQ %N% echo   目标已达成：每个窗口扫码登录不同账号即可。
if %WCNT% GEQ %N% echo   提示：未扫码的窗口闲置几分钟会自动关闭，请尽快扫码登录。
if %WCNT% LSS %N% (
    echo   没有全部打开，可以再运行一次本脚本；
    echo   或者按住 Enter 键连点桌面微信图标 / Shift+双击 / 任务栏右键“新建窗口”。
)
echo.
echo   提示：窗口最小化到托盘后不再计入，窗口数只是参考。
echo.
pause
exit /b 0

rem ==================== 分支 ====================
:enough
cls
echo.
echo   当前已有 %WCNT% 个微信窗口，已达到或超过目标 %N% 个，本次不新开。
echo.
echo   想继续多开：wechat-multi.bat 5
echo   想强制再开：wechat-multi.bat %N% /force
echo.
pause
exit /b 0

:testout
echo.
echo   ==========================================
echo    [测试模式] 不启动
echo    微信路径：%EXE%
echo    进程名  ：%PROC%
echo    当前窗口：%WCNT% 个
echo    目标总数：%N% 个
echo    自动平铺：%ARRANGE%   每行 %COLS% 个   间距 %GAP%px   叠放步进 %CASCADE%px
echo   ==========================================
echo.
pause
exit /b 0

rem ==================== 函数 ====================
rem 校验数量参数：只接受大于 0 的整数，成功返回 0，失败返回 1
:num
set "V=%~1"
echo !V!| findstr /r /c:"^[0-9][0-9]*$" >nul
if errorlevel 1 exit /b 1
set /a N=!V!+0
if !N! LSS 1 exit /b 1
exit /b 0

rem 统计当前有几个带主窗口的微信进程（最小化到托盘的不算）
:countwin
set "WCNT=0"
for /f "delims=" %%A in ('powershell -NoProfile -Command "$c=0; foreach($p in (Get-Process -Name %PROC% -ErrorAction SilentlyContinue)){ if($p.MainWindowHandle -ne 0){ $c=$c+1 } }; Write-Output $c" 2^>nul') do set "WCNT=%%A"
exit /b