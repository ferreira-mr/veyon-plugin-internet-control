@echo off
setlocal
title Veyon - Politicas do aluno

rem Eleva o proprio arquivo uma vez. O menu e os scripts rodam como Administrador.
fltmc >nul 2>&1
if errorlevel 1 (
    echo Solicitando permissao de Administrador...
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath '%~f0' -Verb RunAs -ErrorAction Stop } catch { exit 1 }"
    if errorlevel 1 (
        echo Nao foi possivel obter permissao de Administrador ou o pedido foi cancelado.
        pause
    )
    exit /b
)

:MENU
cls
echo ================================================
echo              Veyon - Politicas do aluno
echo ================================================
echo.
echo [1] Conectar ao Wi-Fi SENAI e bloquear os controles
echo [2] Restaurar os ajustes do Windows e do Veyon
echo [3] Liberar aplicativos e bloquear instalacoes comuns
echo [4] Sair
echo.
choice /c 1234 /n /m "Escolha uma opcao: "
if errorlevel 4 goto FIM
if errorlevel 3 goto APPS
if errorlevel 2 goto RESTAURAR
if errorlevel 1 goto BLOQUEAR_WIFI

:BLOQUEAR_WIFI
if not exist "%~dp0bloqueia-wifi.ps1" (
    echo ERRO: nao encontrei "%~dp0bloqueia-wifi.ps1".
    echo Deixe este BAT na mesma pasta do arquivo PowerShell.
    pause
    goto MENU
)
echo.
echo Aplicando o bloqueio do Wi-Fi...
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0bloqueia-wifi.ps1"
set "RESULTADO=%ERRORLEVEL%"
if not "%RESULTADO%"=="0" echo O script terminou com codigo %RESULTADO%. Consulte o log em ProgramData\VeyonInternetControl\bloqueia-wifi.log.
pause
goto MENU

:RESTAURAR
for %%F in (restaurar_windows_aluno.ps1 bloqueia-wifi.ps1 perfil_sala_aluno.ps1 otimizar_desempenho_aluno.ps1 liberar_apps_bloquear_instalacao.ps1) do (
    if not exist "%~dp0%%F" (
        echo ERRO: falta o arquivo "%~dp0%%F".
        echo Mantenha os arquivos PowerShell na mesma pasta deste BAT.
        pause
        goto MENU
    )
)
echo.
echo A restauracao pede que voce digite RESTAURAR para confirmar.
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0restaurar_windows_aluno.ps1"
set "RESULTADO=%ERRORLEVEL%"
if not "%RESULTADO%"=="0" echo A restauracao terminou com codigo %RESULTADO%. Consulte restauracao_windows.log em ProgramData\VeyonInternetControl.
pause
goto MENU

:APPS
if not exist "%~dp0liberar_apps_bloquear_instalacao.ps1" (
    echo ERRO: nao encontrei "%~dp0liberar_apps_bloquear_instalacao.ps1".
    echo Deixe este BAT na mesma pasta do arquivo PowerShell.
    pause
    goto MENU
)
echo.
echo Liberando a execucao de aplicativos e bloqueando instalacoes comuns...
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0liberar_apps_bloquear_instalacao.ps1" -Mode Apply
set "RESULTADO=%ERRORLEVEL%"
if not "%RESULTADO%"=="0" echo O script terminou com codigo %RESULTADO%. Consulte apps_instalacao.log em ProgramData\VeyonInternetControl.
pause
goto MENU

:FIM
endlocal
exit /b 0
