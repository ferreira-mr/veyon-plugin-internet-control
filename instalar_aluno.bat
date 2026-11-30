@echo off
setlocal enabledelayedexpansion

:: Verifica permissoes de Administrador
net session >nul 2>&1
if errorlevel 1 (
    echo Solicitando permissao de Administrador...
    powershell -NoProfile -Command "Start-Process '%~dpnx0' -Verb RunAs"
    exit /b
)

cd /d "%~dp0"
set "PS_EXE=powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS_EXE=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

set "DEST=C:\Program Files\Veyon\plugins\internetcontrol.dll"
set "SRC="
if exist "%~dp0build\internetcontrol.dll" set "SRC=%~dp0build\internetcontrol.dll"
if not defined SRC if exist "%~dp0internetcontrol.dll" set "SRC=%~dp0internetcontrol.dll"
if not defined SRC (
    echo ERRO: O arquivo internetcontrol.dll precisa estar nesta mesma pasta!
    pause
    exit /b 1
)

echo.
echo ========================================================
echo    Instalador do Plugin no COMPUTADOR DO ALUNO
echo ========================================================
echo.

echo [1/5] Finalizando servico e processos do Veyon...
call :StopVeyon

echo [2/5] Validando DLL do plugin e instalando...
"%PS_EXE%" -NoProfile -Command "$b=[IO.File]::ReadAllBytes($env:SRC);$a=[Text.Encoding]::ASCII.GetString($b);$u=[Text.Encoding]::Unicode.GetString($b);if (($a+$u) -notmatch 'ClassroomMuteSound' -or ($a+$u) -notmatch 'ClassroomReleaseSound') { exit 1 }" 2>nul
if errorlevel 1 (
    echo ERRO: A DLL selecionada nao contem as funcoes de audio atuais. Compile novamente com build.ps1.
    net start VeyonService >nul 2>&1
    pause
    exit /b 1
)
call :InstallDll
if errorlevel 1 (
    echo.
    echo ERRO: Nao foi possivel substituir a DLL diretamente.
    echo O arquivo pode estar bloqueado pelo Windows Defender ou aberto por outro processo.
    echo Reinicie o computador e tente novamente.
    net start VeyonService >nul 2>&1
    pause
    exit /b 1
)

echo [3/5] Aplicando perfil permanente da sala de aula...
if not exist "%~dp0perfil_sala_aluno.ps1" (
    echo ERRO: perfil_sala_aluno.ps1 precisa estar na mesma pasta do instalador.
    net start VeyonService >nul 2>&1
    pause
    exit /b 1
)
"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0perfil_sala_aluno.ps1"
if errorlevel 1 echo AVISO: perfil aplicado com pendencias. Consulte C:\ProgramData\VeyonInternetControl\perfil_sala.log.

echo [4/5] Aplicando ajustes de desempenho sem remover efeitos visuais...
if exist "%~dp0otimizar_desempenho_aluno.ps1" (
    "%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0otimizar_desempenho_aluno.ps1"
    if errorlevel 1 echo AVISO: ajustes de desempenho com pendencias. Consulte C:\ProgramData\VeyonInternetControl\perfil_desempenho.log.
) else (
    echo AVISO: otimizar_desempenho_aluno.ps1 nao encontrado nesta pasta.
)

echo [5/5] Reiniciando servico Veyon...
reg add "HKLM\SOFTWARE\VeyonInternetControl" /v MachineRole /t REG_SZ /d Student /f >nul 2>&1
net start VeyonService >nul 2>&1

echo.
echo Verificando instalacao:
"C:\Program Files\Veyon\veyon-cli.exe" plugin list | findstr /I "InternetControl" >nul 2>&1
if errorlevel 1 (
    echo AVISO: Nao foi possivel confirmar o plugin com o veyon-cli.
) else (
    echo ========================================================
    echo SUCESSO: Plugin InternetControl instalado no Aluno!
    echo Logs em: C:\ProgramData\VeyonInternetControl\internetcontrol.log
    echo ========================================================
)
echo.
pause
exit /b 0


:StopVeyon
net stop VeyonService /y >nul 2>&1
sc stop VeyonService >nul 2>&1

:: Finaliza todos os processos do Veyon
taskkill /F /T /IM veyon-server.exe >nul 2>&1
taskkill /F /T /IM veyon-worker.exe >nul 2>&1
taskkill /F /T /IM veyon-service.exe >nul 2>&1
taskkill /F /T /IM veyon-master.exe >nul 2>&1
taskkill /F /T /IM veyon-configurator.exe >nul 2>&1
taskkill /F /T /IM veyon-cli.exe >nul 2>&1
taskkill /F /T /IM veyon-auth-helper.exe >nul 2>&1

:: Aguarda 2 segundos para liberar os arquivos na memoria
timeout /t 2 /nobreak >nul
exit /b 0


:InstallDll
:: Tentativa 1: copia direta
for /l %%i in (1,1,3) do (
    copy /Y "%SRC%" "%DEST%" >nul 2>&1 && goto :InstallOk
    timeout /t 1 /nobreak >nul
)

:: Tentativa 2: se a DLL antiga estiver em uso, renomeia dentro da mesma pasta (NTFS permite renomear DLL em uso)
echo    Aviso: DLL em uso pelo sistema - contornando bloqueio do Windows...
set "TEMP_OLD=%DEST%.old_%RANDOM%"
move /Y "%DEST%" "!TEMP_OLD!" >nul 2>&1 || ren "%DEST%" "internetcontrol.old_%RANDOM%" >nul 2>&1

:: Copia a nova DLL
copy /Y "%SRC%" "%DEST%" >nul 2>&1 && goto :InstallOk

:: Tentativa 3: Se ainda falhar, forcar finalizacao adicional e tentar novamente
call :StopVeyon
copy /Y "%SRC%" "%DEST%" >nul 2>&1 && goto :InstallOk
exit /b 1

:InstallOk
:: Tenta limpar arquivos antigos temporarios
del /F /Q "C:\Program Files\Veyon\plugins\*.old_*" >nul 2>&1
echo    DLL instalada com sucesso!
exit /b 0
