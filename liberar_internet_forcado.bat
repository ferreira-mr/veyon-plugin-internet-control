@echo off
setlocal EnableExtensions

set "SCRIPT_SELF=%~f0"

:: Verifica permissoes de Administrador e eleva automaticamente se necessario
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Solicitando permissao de Administrador...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:SCRIPT_SELF -Verb RunAs"
    if errorlevel 1 (
        echo.
        echo ERRO: Nao foi possivel solicitar elevacao automatica.
        echo Clique com o botao direito neste arquivo e escolha "Executar como Administrador".
        pause
    )
    exit /b
)

:: Garante execucao do PowerShell 64-bit mesmo se chamado por processo 32-bit
set "PS_EXE=powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" (
    set "PS_EXE=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
)

echo.
echo ============================================================================
echo    LIBERACAO FORCADA E DIAGNOSTICO DE INTERNET - VEYON INTERNETCONTROL
echo ============================================================================
echo.

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -Command "$c=[IO.File]::ReadAllText($env:SCRIPT_SELF,[Text.Encoding]::UTF8); $m='###'+'POWERSHELL_START###'; $i=$c.IndexOf($m); if($i -lt 0){Write-Host 'Marcador interno nao encontrado.' -ForegroundColor Red; exit 99}; .([ScriptBlock]::Create($c.Substring($i+$m.Length)))"
set "PS_RC=%errorlevel%"

if %PS_RC% neq 0 (
    echo.
    echo [AVISO] O modulo PowerShell retornou codigo %PS_RC%. Executando limpeza de contingencia via CMD...
    call :BasicCmdFallback
)

echo.
pause
exit /b %PS_RC%


:BasicCmdFallback
echo [CMD] Finalizando navegadores...
for %%P in (msedge.exe chrome.exe firefox.exe brave.exe opera.exe vivaldi.exe chromium.exe) do (
    taskkill /F /T /IM %%P >nul 2>&1
)

echo [CMD] Parando VeyonService temporariamente...
net stop VeyonService /y >nul 2>&1
taskkill /F /T /IM veyon-server.exe >nul 2>&1
taskkill /F /T /IM veyon-worker.exe >nul 2>&1

echo [CMD] Removendo regras de firewall...
for %%R in (Veyon_Internet_Block_v4 Veyon_Internet_Block_v6 Veyon_Internet_Block Veyon_Internet_AllowVeyon) do (
    netsh advfirewall firewall delete rule name="%%R" >nul 2>&1
)

for /f "tokens=3" %%A in ('reg query "HKLM\SOFTWARE\VeyonInternetControl" /v FirewallEnabledByPlugin /reg:64 2^>nul ^| findstr /I "FirewallEnabledByPlugin"') do (
    if "%%A"=="0x1" (
        netsh advfirewall set allprofiles state off >nul 2>&1
        reg delete "HKLM\SOFTWARE\VeyonInternetControl" /v FirewallEnabledByPlugin /f /reg:64 >nul 2>&1
    )
)
for /f "tokens=3" %%A in ('reg query "HKLM\SOFTWARE\VeyonInternetControl" /v FirewallEnabledByPlugin /reg:32 2^>nul ^| findstr /I "FirewallEnabledByPlugin"') do (
    if "%%A"=="0x1" (
        netsh advfirewall set allprofiles state off >nul 2>&1
        reg delete "HKLM\SOFTWARE\VeyonInternetControl" /v FirewallEnabledByPlugin /f /reg:32 >nul 2>&1
    )
)

echo [CMD] Removendo politicas de HKLM, HKCU e todos os usuarios em HKEY_USERS...
for %%R in (64 32) do (
    reg add "HKLM\SOFTWARE\VeyonInternetControl" /v Blocked /t REG_DWORD /d 0 /f /reg:%%R >nul 2>&1
    reg add "HKLM\SOFTWARE\VeyonInternetControl" /v EmergencyUnblock /t REG_DWORD /d 1 /f /reg:%%R >nul 2>&1
    reg delete "HKLM\SOFTWARE\VeyonInternetControl" /v OriginalPolicyBackup /f /reg:%%R >nul 2>&1
    for %%K in ("Microsoft\Edge" "Google\Chrome" "BraveSoftware\Brave" "Opera" "Opera Software\Opera" "Opera Software\Opera GX" "Vivaldi" "Chromium") do (
        for %%L in (URLBlocklist URLBlacklist URLAllowlist URLWhitelist) do (
            reg delete "HKLM\SOFTWARE\Policies\%%~K\%%L" /f /reg:%%R >nul 2>&1
            reg delete "HKCU\SOFTWARE\Policies\%%~K\%%L" /f /reg:%%R >nul 2>&1
        )
        for %%V in (StartupBoostEnabled BackgroundModeEnabled GuidedSwitchEnabled ImplicitSignInEnabled NonMicrosoftAccountSignInEnabled BrowserAddProfileEnabled BrowserGuestModeEnabled InPrivateModeAvailability IncognitoModeAvailability QuicAllowed BuiltInDnsClientEnabled BrowserSignin NonRemovableProfileEnabled) do (
            reg delete "HKLM\SOFTWARE\Policies\%%~K" /v %%V /f /reg:%%R >nul 2>&1
            reg delete "HKCU\SOFTWARE\Policies\%%~K" /v %%V /f /reg:%%R >nul 2>&1
        )
    )
    reg delete "HKLM\SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter" /f /reg:%%R >nul 2>&1
    reg delete "HKCU\SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter" /f /reg:%%R >nul 2>&1
    reg delete "HKLM\SOFTWARE\Policies\Mozilla\Firefox" /v DisablePrivateBrowsing /f /reg:%%R >nul 2>&1
    reg delete "HKCU\SOFTWARE\Policies\Mozilla\Firefox" /v DisablePrivateBrowsing /f /reg:%%R >nul 2>&1
)

for /f "delims=" %%U in ('reg query HKU 2^>nul ^| findstr /I "S-1-5-21-" ^| findstr /V /I "_Classes"') do (
    for %%R in (64 32) do (
        for %%K in ("Microsoft\Edge" "Google\Chrome" "BraveSoftware\Brave" "Opera" "Opera Software\Opera" "Opera Software\Opera GX" "Vivaldi" "Chromium") do (
            for %%L in (URLBlocklist URLBlacklist URLAllowlist URLWhitelist) do (
                reg delete "%%U\SOFTWARE\Policies\%%~K\%%L" /f /reg:%%R >nul 2>&1
            )
            for %%V in (StartupBoostEnabled BackgroundModeEnabled GuidedSwitchEnabled ImplicitSignInEnabled NonMicrosoftAccountSignInEnabled BrowserAddProfileEnabled BrowserGuestModeEnabled InPrivateModeAvailability IncognitoModeAvailability QuicAllowed BuiltInDnsClientEnabled BrowserSignin NonRemovableProfileEnabled) do (
                reg delete "%%U\SOFTWARE\Policies\%%~K" /v %%V /f /reg:%%R >nul 2>&1
            )
        )
        reg delete "%%U\SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter" /f /reg:%%R >nul 2>&1
        reg delete "%%U\SOFTWARE\Policies\Mozilla\Firefox" /v DisablePrivateBrowsing /f /reg:%%R >nul 2>&1
    )
)

ipconfig /flushdns >nul 2>&1
net start VeyonService >nul 2>&1
echo [CMD] Limpeza de contingencia finalizada.
exit /b 0


# ###POWERSHELL_START###
$ErrorActionPreference = 'Continue'

$LogDir  = 'C:\ProgramData\VeyonInternetControl'
$LogFile = Join-Path $LogDir 'emergency_unblock.log'
$PluginLog = Join-Path $LogDir 'internetcontrol.log'

try {
    New-Item -Path 'HKLM:\SOFTWARE\VeyonInternetControl' -Force | Out-Null
    New-ItemProperty -Path 'HKLM:\SOFTWARE\VeyonInternetControl' -Name EmergencyUnblock -Value 1 -PropertyType DWord -Force | Out-Null
} catch {}

try {
    if (-not (Test-Path $LogDir)) {
        New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
    }
} catch {}

function Write-Log {
    param(
        [string]$Message,
        [string]$Level = 'INFO'
    )
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $line = "$ts [$Level] $Message"
    try {
        Add-Content -Path $LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}

    $color = 'Gray'
    switch ($Level) {
        'OK'     { $color = 'Green' }
        'CLEAN'  { $color = 'Cyan' }
        'WARN'   { $color = 'Yellow' }
        'ERR'    { $color = 'Red' }
        'HEAD'   { $color = 'White' }
        default  { $color = 'Gray' }
    }
    Write-Host $Message -ForegroundColor $color
}

# P/Invoke nativo para DNS, GPO refresh e TakeOwnership de registro se necessario
if (-not ([System.Management.Automation.PSTypeName]'VeyonNativeHelper').Type) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class VeyonNativeHelper
{
    [DllImport("dnsapi.dll", SetLastError = true)]
    public static extern bool DnsFlushResolverCache();

    [DllImport("userenv.dll", SetLastError = true)]
    public static extern bool RefreshPolicyEx(bool bMachine, uint dwOptions);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr SendMessageTimeoutW(
        IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam,
        uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool LookupPrivilegeValueW(string lpSystemName, string lpName, out LUID lpLuid);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool AdjustTokenPrivileges(
        IntPtr TokenHandle, bool DisableAllPrivileges, ref TOKEN_PRIVILEGES NewState,
        uint BufferLength, IntPtr PreviousState, IntPtr ReturnLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();

    [StructLayout(LayoutKind.Sequential)]
    private struct LUID
    {
        public uint LowPart;
        public int HighPart;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct LUID_AND_ATTRIBUTES
    {
        public LUID Luid;
        public uint Attributes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct TOKEN_PRIVILEGES
    {
        public uint PrivilegeCount;
        public LUID_AND_ATTRIBUTES Privileges;
    }

    public static bool EnablePrivilege(string name)
    {
        IntPtr hToken;
        if (!OpenProcessToken(GetCurrentProcess(), 0x0020 | 0x0008, out hToken))
            return false;
        try
        {
            LUID luid;
            if (!LookupPrivilegeValueW(null, name, out luid))
                return false;
            TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES();
            tp.PrivilegeCount = 1;
            tp.Privileges.Luid = luid;
            tp.Privileges.Attributes = 0x00000002; // SE_PRIVILEGE_ENABLED
            return AdjustTokenPrivileges(hToken, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero)
                && Marshal.GetLastWin32Error() == 0;
        }
        finally
        {
            CloseHandle(hToken);
        }
    }
}
"@ -ErrorAction SilentlyContinue | Out-Null
}

# ============================================================================
# [1/7] DIAGNOSTICO INICIAL
# ============================================================================
Write-Log "------------------------------------------------------------------------" 'HEAD'
Write-Log "[1/7] Coletando diagnostico inicial do computador..." 'HEAD'
$currentUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
Write-Log "Computador: $env:COMPUTERNAME | Conta executando script: $currentUser | PS $($PSVersionTable.PSVersion)"

try {
    $explorers = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction SilentlyContinue
    if ($explorers) {
        $loggedUsers = @()
        foreach ($exp in $explorers) {
            $owner = $exp.GetOwner()
            if ($owner -and $owner.User) {
                $loggedUsers += "$($owner.Domain)\$($owner.User)"
            }
        }
        if ($loggedUsers.Count -gt 0) {
            Write-Log ("Sessao(oes) grafica(s) ativa(s): " + (($loggedUsers | Select-Object -Unique) -join ', '))
        }
    }
} catch {}

if (Test-Path $PluginLog) {
    Write-Log "Ultimas linhas do log do plugin ($PluginLog):"
    $tail = Get-Content -Path $PluginLog -Tail 10 -ErrorAction SilentlyContinue
    foreach ($l in $tail) {
        Write-Log "   | $l"
    }
} else {
    Write-Log "Log do plugin nao encontrado em $PluginLog (plugin pode nao ter rodado nesta maquina)." 'WARN'
}

# ============================================================================
# [2/7] PARAR TEMPORARIAMENTE O VEYONSERVICE (EVITA ESTADO PRESO EM MEMORIA)
# ============================================================================
Write-Log "" 'HEAD'
Write-Log "[2/7] Verificando servico e processos do Veyon..." 'HEAD'
$veyonSvc = Get-Service -Name 'VeyonService' -ErrorAction SilentlyContinue
$veyonWasPresent = ($null -ne $veyonSvc)
$veyonWasRunning = ($veyonSvc -and $veyonSvc.Status -eq 'Running')

if ($veyonWasPresent) {
    Write-Log "VeyonService encontrado (Status atual: $($veyonSvc.Status), StartType: $($veyonSvc.StartType))."
    if ($veyonSvc.Status -ne 'Stopped') {
        try {
            Stop-Service -Name 'VeyonService' -Force -ErrorAction SilentlyContinue
            $veyonSvc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(6))
            Write-Log "VeyonService parado temporariamente." 'OK'
        } catch {
            Write-Log "VeyonService demorou para parar - encerrando processos veyon-server/worker." 'WARN'
        }
    }
    foreach ($vp in @('veyon-server', 'veyon-worker', 'veyon-service')) {
        $procs = Get-Process -Name $vp -ErrorAction SilentlyContinue
        if ($procs) {
            & taskkill.exe /F /T /IM "$vp.exe" 2>&1 | Out-Null
            Write-Log "Processo $vp.exe finalizado." 'CLEAN'
        }
    }
} else {
    Write-Log "VeyonService nao esta instalado nesta maquina." 'WARN'
}

# ============================================================================
# [3/7] ENCERRAR TODOS OS NAVEGADORES (INCLUINDO EDGE EM SEGUNDO PLANO)
# ============================================================================
Write-Log "" 'HEAD'
Write-Log "[3/7] Encerrando navegadores abertos e processos em segundo plano..." 'HEAD'
$browserNames = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'vivaldi', 'chromium')
$killedBrowsers = 0

function Stop-AllBrowsers {
    $count = 0
    foreach ($b in $browserNames) {
        $running = Get-Process -Name $b -ErrorAction SilentlyContinue
        if ($running) {
            $count += $running.Count
            & taskkill.exe /F /T /IM "$b.exe" 2>&1 | Out-Null
            Get-Process -Name $b -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Write-Log "Encerrado(s) $($running.Count) processo(s) de $b.exe" 'CLEAN'
        }
    }
    return $count
}

$killedBrowsers = Stop-AllBrowsers
if ($killedBrowsers -eq 0) {
    Write-Log "Nenhum processo de navegador estava em execucao."
}

# ============================================================================
# [4/7] LIMPEZA PROFUNDA DO FIREWALL DO WINDOWS E ESTADO DO PLUGIN
# ============================================================================
Write-Log "" 'HEAD'
Write-Log "[4/7] Removendo regras de firewall e restaurando estado original..." 'HEAD'

$fwDeletedCount = 0

# Garante BFE e MpsSvc ativos se possivel
foreach ($svcName in @('BFE', 'MpsSvc')) {
    $s = Get-Service -Name $svcName -ErrorAction SilentlyContinue
    if ($s -and $s.Status -ne 'Running' -and $s.StartType -ne 'Disabled') {
        try { Start-Service -Name $svcName -ErrorAction SilentlyContinue } catch {}
    }
}

# 4a. Via COM INetFwPolicy2 (remove duplicatas em loop)
try {
    $fwPolicy = New-Object -ComObject HNetCfg.FwPolicy2
    $toRemove = New-Object System.Collections.Generic.List[string]
    foreach ($rule in $fwPolicy.Rules) {
        $n = [string]$rule.Name
        $d = [string]$rule.Description
        if ($n -like '*Veyon_Internet*' -or
            $d -like '*Veyon Internet Control*' -or
            $d -like '*Veyon communication allow rule*') {
            $toRemove.Add($n)
        }
    }
    $uniqueNames = $toRemove | Select-Object -Unique
    foreach ($rName in $uniqueNames) {
        $iter = 0
        while ($iter -lt 50) {
            $iter++
            try {
                $still = $false
                foreach ($r in $fwPolicy.Rules) {
                    if ([string]$r.Name -eq $rName) { $still = $true; break }
                }
                if (-not $still) { break }
                $fwPolicy.Rules.Remove($rName)
                $fwDeletedCount++
                Write-Log "Regra COM removida: $rName" 'CLEAN'
            } catch {
                break
            }
        }
    }
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($fwPolicy)
} catch {
    Write-Log "Falha ao consultar firewall via COM: $($_.Exception.Message)" 'WARN'
}

# 4b. Via NetSecurity (PersistentStore e ActiveStore)
if (Get-Command Get-NetFirewallRule -ErrorAction SilentlyContinue) {
    foreach ($store in @('PersistentStore', 'ActiveStore')) {
        try {
            $rules = Get-NetFirewallRule -PolicyStore $store -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -like '*Veyon_Internet*' -or
                $_.DisplayName -like '*Veyon_Internet*' -or
                $_.Description -like '*Veyon Internet Control*' -or
                $_.Description -like '*Veyon communication allow rule*'
            }
            foreach ($r in $rules) {
                Remove-NetFirewallRule -Name $r.Name -PolicyStore $store -ErrorAction SilentlyContinue
                $fwDeletedCount++
                Write-Log "Regra NetSecurity ($store) removida: $($r.DisplayName) [$($r.Name)]" 'CLEAN'
            }
        } catch {}
    }
}

# 4c. Via netsh advfirewall
foreach ($rn in @('Veyon_Internet_Block_v4', 'Veyon_Internet_Block_v6', 'Veyon_Internet_Block', 'Veyon_Internet_AllowVeyon')) {
    $out = & netsh.exe advfirewall firewall delete rule name="$rn" 2>&1
    if ($LASTEXITCODE -eq 0) {
        $fwDeletedCount++
        Write-Log "Regra netsh removida: $rn" 'CLEAN'
    }
}

# 4d. Limpeza direta no registro de regras do firewall (caso alguma entrada orfa tenha ficado)
$fwRegPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules'
if (Test-Path $fwRegPath) {
    try {
        $props = (Get-Item -Path $fwRegPath).Property
        foreach ($p in $props) {
            $val = [string](Get-ItemPropertyValue -Path $fwRegPath -Name $p -ErrorAction SilentlyContinue)
            if ($p -like '*Veyon_Internet*' -or
                $val -like '*Veyon_Internet*' -or
                $val -like '*Veyon Internet Control*' -or
                $val -like '*Veyon communication allow rule*') {
                Remove-ItemProperty -Path $fwRegPath -Name $p -ErrorAction SilentlyContinue
                $fwDeletedCount++
                Write-Log "Entrada residual removida de FirewallRules no registro: $p" 'CLEAN'
            }
        }
    } catch {}
}

if ($fwDeletedCount -eq 0) {
    Write-Log "Nenhuma regra de firewall do plugin encontrada."
} else {
    Write-Log "Total de operacoes de remocao de firewall: $fwDeletedCount" 'OK'
}

# 4e. Restaurar FirewallEnabledByPlugin (se o plugin ligou o firewall que antes estava desligado)
$fwWasEnabledByPlugin = $false
foreach ($view in @([Microsoft.Win32.RegistryView]::Registry64, [Microsoft.Win32.RegistryView]::Registry32)) {
    try {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $view)
        try {
            $stateKey = $base.OpenSubKey('SOFTWARE\VeyonInternetControl', $true)
            if ($stateKey) {
                try {
                    $val = $stateKey.GetValue('FirewallEnabledByPlugin', 0)
                    if ([int]$val -eq 1) {
                        $fwWasEnabledByPlugin = $true
                    }
                    $stateKey.SetValue('Blocked', 0, [Microsoft.Win32.RegistryValueKind]::DWord)
                    $stateKey.DeleteValue('OriginalPolicyBackup', $false)
                    $stateKey.DeleteValue('FirewallEnabledByPlugin', $false)
                } finally {
                    $stateKey.Dispose()
                }
            }
        } finally {
            $base.Dispose()
        }
    } catch {}
}

if ($fwWasEnabledByPlugin) {
    Write-Log "FirewallEnabledByPlugin=1 detectado: restaurando Firewall do Windows para estado desativado anterior..." 'CLEAN'
    try {
        $fwPolicy = New-Object -ComObject HNetCfg.FwPolicy2
        $fwPolicy.FirewallEnabled(1) = $false
        $fwPolicy.FirewallEnabled(2) = $false
        $fwPolicy.FirewallEnabled(4) = $false
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($fwPolicy)
    } catch {}
    if (Get-Command Set-NetFirewallProfile -ErrorAction SilentlyContinue) {
        Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled False -ErrorAction SilentlyContinue
    }
    & netsh.exe advfirewall set allprofiles state off 2>&1 | Out-Null
    Write-Log "Perfis de firewall restaurados para OFF." 'OK'
}

# 4f. Auditoria de outras regras de bloqueio de saida ou DefaultOutboundAction=Block
try {
    if (Get-Command Get-NetFirewallProfile -ErrorAction SilentlyContinue) {
        $profiles = Get-NetFirewallProfile -ErrorAction SilentlyContinue
        foreach ($prof in $profiles) {
            $outAction = [string]$prof.DefaultOutboundAction
            if ($prof.Enabled -eq $true -and $outAction -eq 'Block') {
                Write-Log "ALERTA: Perfil de Firewall '$($prof.Name)' esta ATIVO com DefaultOutboundAction = Block (bloqueia toda saida sem regra Allow)!" 'WARN'
            }
        }
    }
    $fwPolicyAudit = New-Object -ComObject HNetCfg.FwPolicy2
    $otherOutBlocks = @()
    foreach ($rule in $fwPolicyAudit.Rules) {
        # Direction: 2 = OUT, Action: 0 = BLOCK
        if ($rule.Enabled -and $rule.Direction -eq 2 -and $rule.Action -eq 0) {
            $otherOutBlocks += "$($rule.Name) [Remote: $($rule.RemoteAddresses)]"
        }
    }
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($fwPolicyAudit)
    if ($otherOutBlocks.Count -gt 0) {
        Write-Log "Outras regras de firewall de SAIDA (Block) ainda ativas no Windows ($($otherOutBlocks.Count)):" 'WARN'
        foreach ($ob in ($otherOutBlocks | Select-Object -First 10)) {
            Write-Log "   -> $ob" 'WARN'
        }
    }
} catch {}

# ============================================================================
# [5/7] LIMPEZA PROFUNDA DE POLITICAS (HKLM, HKCU, HKU\<SID> E NTUSER.DAT)
# ============================================================================
Write-Log "" 'HEAD'
Write-Log "[5/7] Limpando politicas de navegadores em HKLM, HKCU, HKEY_USERS e perfis offline..." 'HEAD'

[void][VeyonNativeHelper]::EnablePrivilege('SeTakeOwnershipPrivilege')
[void][VeyonNativeHelper]::EnablePrivilege('SeRestorePrivilege')
[void][VeyonNativeHelper]::EnablePrivilege('SeBackupPrivilege')

$chromiumRoots = @(
    'SOFTWARE\Policies\Microsoft\Edge',
    'SOFTWARE\Policies\Google\Chrome',
    'SOFTWARE\Policies\BraveSoftware\Brave',
    'SOFTWARE\Policies\Opera',
    'SOFTWARE\Policies\Opera Software\Opera',
    'SOFTWARE\Policies\Opera Software\Opera GX',
    'SOFTWARE\Policies\Vivaldi',
    'SOFTWARE\Policies\Chromium'
)
$listSubkeys = @('URLBlocklist', 'URLBlacklist', 'URLAllowlist', 'URLWhitelist')
$policyDwords = @(
    'StartupBoostEnabled',
    'BackgroundModeEnabled',
    'GuidedSwitchEnabled',
    'ImplicitSignInEnabled',
    'NonMicrosoftAccountSignInEnabled',
    'BrowserAddProfileEnabled',
    'BrowserGuestModeEnabled',
    'InPrivateModeAvailability',
    'IncognitoModeAvailability',
    'QuicAllowed',
    'BuiltInDnsClientEnabled',
    'BrowserSignin',
    'NonRemovableProfileEnabled'
)

$stats = @{
    RegChanges = 0
    RegErrors  = 0
}

function Grant-AdminRegistryAccess {
    param(
        [Microsoft.Win32.RegistryKey]$RootKey,
        [string]$SubPath
    )
    try {
        $k = $RootKey.OpenSubKey($SubPath, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::TakeOwnership)
        if ($k) {
            try {
                $adminSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
                $sec = $k.GetAccessControl()
                $sec.SetOwner($adminSid)
                $k.SetAccessControl($sec)
            } finally {
                $k.Dispose()
            }
        }
        $k2 = $RootKey.OpenSubKey($SubPath, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::ChangePermissions)
        if ($k2) {
            try {
                $adminSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
                $sec = $k2.GetAccessControl()
                $rule = New-Object System.Security.AccessControl.RegistryAccessRule(
                    $adminSid,
                    [System.Security.AccessControl.RegistryRights]::FullControl,
                    ([System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit),
                    [System.Security.AccessControl.PropagationFlags]::None,
                    [System.Security.AccessControl.AccessControlType]::Allow
                )
                $sec.AddAccessRule($rule)
                $k2.SetAccessControl($sec)
            } finally {
                $k2.Dispose()
            }
        }
        return $true
    } catch {
        return $false
    }
}

function Remove-EmptyParentKey {
    param(
        [Microsoft.Win32.RegistryKey]$BaseKey,
        [string]$SubPath
    )
    $parts = $SubPath.Split('\')
    if ($parts.Length -lt 2) { return }
    $parentPath = ($parts[0..($parts.Length - 2)] -join '\')
    $leafName = $parts[$parts.Length - 1]

    $check = $BaseKey.OpenSubKey($SubPath, $false)
    if (-not $check) { return }
    $empty = ($check.SubKeyCount -eq 0 -and $check.ValueCount -eq 0)
    $check.Dispose()

    if ($empty) {
        try {
            $parent = $BaseKey.OpenSubKey($parentPath, $true)
            if ($parent) {
                try {
                    $parent.DeleteSubKey($leafName, $false)
                } finally {
                    $parent.Dispose()
                }
            }
        } catch {}
    }
}

function Clear-PolicyTreeInHive {
    param(
        [Microsoft.Win32.RegistryHive]$Hive,
        [string]$HiveLabel,
        [string]$PrefixPath
    )
    $views = @([Microsoft.Win32.RegistryView]::Registry64, [Microsoft.Win32.RegistryView]::Registry32)
    foreach ($view in $views) {
        $viewLabel = if ($view -eq [Microsoft.Win32.RegistryView]::Registry64) { '64-bit' } else { '32-bit' }
        $base = $null
        try {
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, $view)

            foreach ($cRoot in $chromiumRoots) {
                $fullRoot = if ($PrefixPath) { "$PrefixPath\$cRoot" } else { $cRoot }
                $key = $null
                try {
                    $key = $base.OpenSubKey($fullRoot, $true)
                } catch [System.UnauthorizedAccessException] {
                    if (Grant-AdminRegistryAccess -RootKey $base -SubPath $fullRoot) {
                        try { $key = $base.OpenSubKey($fullRoot, $true) } catch {}
                    }
                } catch {}

                if ($key) {
                    try {
                        foreach ($sub in $listSubkeys) {
                            $hasSub = $key.OpenSubKey($sub, $false)
                            if ($hasSub) {
                                $hasSub.Dispose()
                                try {
                                    $key.DeleteSubKeyTree($sub, $false)
                                    $stats.RegChanges++
                                    Write-Log "Removida subchave [$HiveLabel ($viewLabel)]: $fullRoot\$sub" 'CLEAN'
                                } catch [System.UnauthorizedAccessException] {
                                    if (Grant-AdminRegistryAccess -RootKey $base -SubPath "$fullRoot\$sub") {
                                        $key.DeleteSubKeyTree($sub, $false)
                                        $stats.RegChanges++
                                        Write-Log "Removida subchave apos ajustar ACL [$HiveLabel ($viewLabel)]: $fullRoot\$sub" 'CLEAN'
                                    } else {
                                        $stats.RegErrors++
                                        Write-Log "ERRO de permissao ao remover [$HiveLabel ($viewLabel)]: $fullRoot\$sub" 'ERR'
                                    }
                                } catch {
                                    $stats.RegErrors++
                                    Write-Log "ERRO ao remover [$HiveLabel ($viewLabel)] ${fullRoot}\${sub}: $($_.Exception.Message)" 'ERR'
                                }
                            }
                        }

                        foreach ($valName in $policyDwords) {
                            if ($null -ne $key.GetValue($valName, $null)) {
                                try {
                                    $key.DeleteValue($valName, $false)
                                    $stats.RegChanges++
                                    Write-Log "Removido valor [$HiveLabel ($viewLabel)]: $fullRoot -> $valName" 'CLEAN'
                                } catch {
                                    $stats.RegErrors++
                                    Write-Log "ERRO ao remover valor [$HiveLabel ($viewLabel)] ${fullRoot}\${valName}: $($_.Exception.Message)" 'ERR'
                                }
                            }
                        }
                    } finally {
                        $key.Dispose()
                    }

                    Remove-EmptyParentKey -BaseKey $base -SubPath $fullRoot
                    $vendorParent = Split-Path -Path $fullRoot -Parent
                    if ($vendorParent -and ($vendorParent -notlike '*\Policies')) {
                        Remove-EmptyParentKey -BaseKey $base -SubPath $vendorParent
                    }
                }
            }

            # Firefox
            $ffBase = if ($PrefixPath) { "$PrefixPath\SOFTWARE\Policies\Mozilla\Firefox" } else { 'SOFTWARE\Policies\Mozilla\Firefox' }
            $ffKey = $null
            try {
                $ffKey = $base.OpenSubKey($ffBase, $true)
            } catch [System.UnauthorizedAccessException] {
                if (Grant-AdminRegistryAccess -RootKey $base -SubPath $ffBase) {
                    try { $ffKey = $base.OpenSubKey($ffBase, $true) } catch {}
                }
            } catch {}

            if ($ffKey) {
                try {
                    $wf = $ffKey.OpenSubKey('WebsiteFilter', $false)
                    if ($wf) {
                        $wf.Dispose()
                        try {
                            $ffKey.DeleteSubKeyTree('WebsiteFilter', $false)
                            $stats.RegChanges++
                            Write-Log "Removida subchave [$HiveLabel ($viewLabel)]: $ffBase\WebsiteFilter" 'CLEAN'
                        } catch {
                            $stats.RegErrors++
                            Write-Log "ERRO ao remover Firefox WebsiteFilter [$HiveLabel ($viewLabel)]: $($_.Exception.Message)" 'ERR'
                        }
                    }
                    if ($null -ne $ffKey.GetValue('DisablePrivateBrowsing', $null)) {
                        $ffKey.DeleteValue('DisablePrivateBrowsing', $false)
                        $stats.RegChanges++
                        Write-Log "Removido valor [$HiveLabel ($viewLabel)]: $ffBase -> DisablePrivateBrowsing" 'CLEAN'
                    }
                } finally {
                    $ffKey.Dispose()
                }
                Remove-EmptyParentKey -BaseKey $base -SubPath $ffBase
                $mozParent = Split-Path -Path $ffBase -Parent
                Remove-EmptyParentKey -BaseKey $base -SubPath $mozParent
            }
        } finally {
            if ($base) { $base.Dispose() }
        }
    }
}

# 5a. HKLM e HKCU
Clear-PolicyTreeInHive -Hive ([Microsoft.Win32.RegistryHive]::LocalMachine) -HiveLabel 'HKLM' -PrefixPath ''
Clear-PolicyTreeInHive -Hive ([Microsoft.Win32.RegistryHive]::CurrentUser)  -HiveLabel 'HKCU' -PrefixPath ''

# 5b. TODOS os SIDs montados em HKEY_USERS (resolve o bug de elevacao UAC para outra conta!)
$mountedSids = New-Object System.Collections.Generic.HashSet[string]([StringComparer]::OrdinalIgnoreCase)
try {
    $hkuBase = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users, [Microsoft.Win32.RegistryView]::Registry64)
    try {
        foreach ($subSid in $hkuBase.GetSubKeyNames()) {
            if ($subSid -like '*_Classes') { continue }
            [void]$mountedSids.Add($subSid)
            if ($subSid -like 'S-1-5-21-*' -or $subSid -eq '.DEFAULT' -or $subSid -eq 'S-1-5-18' -or $subSid -eq 'S-1-5-19' -or $subSid -eq 'S-1-5-20') {
                Clear-PolicyTreeInHive -Hive ([Microsoft.Win32.RegistryHive]::Users) -HiveLabel "HKU\$subSid" -PrefixPath $subSid
            }
        }
    } finally {
        $hkuBase.Dispose()
    }
} catch {
    Write-Log "Erro ao enumerar HKEY_USERS: $($_.Exception.Message)" 'ERR'
}

# 5c. Perfis de usuarios NAO logados no momento (NTUSER.DAT offline)
$profileListPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
if (Test-Path $profileListPath) {
    $idx = 0
    foreach ($profKey in (Get-ChildItem -Path $profileListPath -ErrorAction SilentlyContinue)) {
        $sidName = $profKey.PSChildName
        if ($sidName -notlike 'S-1-5-21-*') { continue }
        if ($mountedSids.Contains($sidName)) { continue }

        $profDir = (Get-ItemProperty -Path $profKey.PSPath -Name ProfileImagePath -ErrorAction SilentlyContinue).ProfileImagePath
        if (-not $profDir) { continue }
        $ntuser = Join-Path $profDir 'NTUSER.DAT'
        if (-not (Test-Path $ntuser)) { continue }

        $idx++
        $tempHive = "HKU\VeyonTmp_$idx"
        $loadOut = & reg.exe load $tempHive "$ntuser" 2>&1
        if ($LASTEXITCODE -eq 0) {
            $offlineHits = 0
            try {
                foreach ($regBit in @('64', '32')) {
                    foreach ($cRoot in $chromiumRoots) {
                        foreach ($sub in $listSubkeys) {
                            $target = "$tempHive\$cRoot\$sub"
                            & reg.exe query "$target" /reg:$regBit *>$null
                            if ($LASTEXITCODE -eq 0) {
                                & reg.exe delete "$target" /f /reg:$regBit *>$null
                                if ($LASTEXITCODE -eq 0) { $offlineHits++; $stats.RegChanges++ }
                            }
                        }
                        foreach ($valName in $policyDwords) {
                            & reg.exe query "$tempHive\$cRoot" /v "$valName" /reg:$regBit *>$null
                            if ($LASTEXITCODE -eq 0) {
                                & reg.exe delete "$tempHive\$cRoot" /v "$valName" /f /reg:$regBit *>$null
                                if ($LASTEXITCODE -eq 0) { $offlineHits++; $stats.RegChanges++ }
                            }
                        }
                    }
                    & reg.exe query "$tempHive\SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter" /reg:$regBit *>$null
                    if ($LASTEXITCODE -eq 0) {
                        & reg.exe delete "$tempHive\SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter" /f /reg:$regBit *>$null
                        if ($LASTEXITCODE -eq 0) { $offlineHits++; $stats.RegChanges++ }
                    }
                    & reg.exe query "$tempHive\SOFTWARE\Policies\Mozilla\Firefox" /v DisablePrivateBrowsing /reg:$regBit *>$null
                    if ($LASTEXITCODE -eq 0) {
                        & reg.exe delete "$tempHive\SOFTWARE\Policies\Mozilla\Firefox" /v DisablePrivateBrowsing /f /reg:$regBit *>$null
                        if ($LASTEXITCODE -eq 0) { $offlineHits++; $stats.RegChanges++ }
                    }
                }
            } finally {
                [GC]::Collect()
                [GC]::WaitForPendingFinalizers()
                & reg.exe unload $tempHive *>$null
            }
            if ($offlineHits -gt 0) {
                Write-Log "Perfil offline limpo ($profDir - $sidName): $offlineHits politica(s) removida(s)." 'CLEAN'
            }
        } else {
            Write-Log "Nao foi possivel carregar perfil offline $ntuser ($loadOut)" 'WARN'
        }
    }
}

# Verifica policies.json do Firefox se existir
foreach ($ffJson in @(
    'C:\Program Files\Mozilla Firefox\distribution\policies.json',
    'C:\Program Files (x86)\Mozilla Firefox\distribution\policies.json'
)) {
    if (Test-Path $ffJson) {
        $content = Get-Content -Path $ffJson -Raw -ErrorAction SilentlyContinue
        if ($content -match 'WebsiteFilter') {
            Write-Log "AVISO: Encontrado 'WebsiteFilter' em $ffJson!" 'WARN'
        }
    }
}

if ($stats.RegChanges -eq 0 -and $stats.RegErrors -eq 0) {
    Write-Log "Nenhuma politica de bloqueio residual encontrada no registro."
} else {
    Write-Log "Limpeza de registro concluida: $($stats.RegChanges) entrada(s) removida(s), $($stats.RegErrors) erro(s)." $(if ($stats.RegErrors -gt 0) { 'WARN' } else { 'OK' })
}

# 5d. Pos-verificacao: confirmar que nenhuma politica de bloqueio permaneceu
$remainingPolicies = New-Object System.Collections.Generic.List[string]
function Test-RemainingInHive {
    param([Microsoft.Win32.RegistryHive]$Hive, [string]$Label, [string]$PrefixPath)
    foreach ($view in @([Microsoft.Win32.RegistryView]::Registry64, [Microsoft.Win32.RegistryView]::Registry32)) {
        $vLbl = if ($view -eq [Microsoft.Win32.RegistryView]::Registry64) { '64' } else { '32' }
        $b = $null
        try {
            $b = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, $view)
            foreach ($cRoot in $chromiumRoots) {
                $full = if ($PrefixPath) { "$PrefixPath\$cRoot" } else { $cRoot }
                foreach ($sub in $listSubkeys) {
                    $k = $b.OpenSubKey("$full\$sub", $false)
                    if ($k) { $k.Dispose(); $remainingPolicies.Add("$Label($vLbl): $full\$sub") }
                }
            }
            $ffFull = if ($PrefixPath) { "$PrefixPath\SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter" } else { 'SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter' }
            $kf = $b.OpenSubKey($ffFull, $false)
            if ($kf) { $kf.Dispose(); $remainingPolicies.Add("$Label($vLbl): $ffFull") }
        } catch {} finally { if ($b) { $b.Dispose() } }
    }
}
Test-RemainingInHive -Hive ([Microsoft.Win32.RegistryHive]::LocalMachine) -Label 'HKLM' -PrefixPath ''
foreach ($sid in $mountedSids) {
    if ($sid -like 'S-1-5-21-*') {
        Test-RemainingInHive -Hive ([Microsoft.Win32.RegistryHive]::Users) -Label "HKU\$sid" -PrefixPath $sid
    }
}
if ($remainingPolicies.Count -gt 0) {
    Write-Log "ALERTA: Ainda restam politicas no registro (pode ser GPO de dominio ou bloqueio externo):" 'ERR'
    foreach ($rp in $remainingPolicies) { Write-Log "   -> $rp" 'ERR' }
} else {
    Write-Log "Verificado: zero politicas URLBlocklist/WebsiteFilter restantes no registro." 'OK'
}

# ============================================================================
# [6/7] HOSTS, AUDITORIA DE PROXY/DNS, FLUSH DNS E ATUALIZACAO DE POLITICAS
# ============================================================================
Write-Log "" 'HEAD'
Write-Log "[6/7] Limpando hosts, atualizando DNS/GPO e auditando proxy..." 'HEAD'

$hostsPath = 'C:\Windows\System32\drivers\etc\hosts'
if (Test-Path $hostsPath) {
    try {
        $hostsRaw = [IO.File]::ReadAllText($hostsPath)
        if ($hostsRaw -match [regex]::Escape('# --- VEYON INTERNET CONTROL START ---')) {
            $fi = Get-Item -Path $hostsPath -Force
            $wasRo = $fi.IsReadOnly
            if ($wasRo) { $fi.IsReadOnly = $false }
            $cleaned = [regex]::Replace($hostsRaw, '(?s)\r?\n?# --- VEYON INTERNET CONTROL START ---.*?# --- VEYON INTERNET CONTROL END ---\r?\n?', '')
            if ($cleaned -eq $hostsRaw) {
                # Marcador START sem END
                $cleaned = [regex]::Replace($hostsRaw, '(?s)\r?\n?# --- VEYON INTERNET CONTROL START ---.*$', '')
            }
            [IO.File]::WriteAllText($hostsPath, $cleaned)
            if ($wasRo) { $fi.IsReadOnly = $true }
            Write-Log "Entradas do plugin removidas do arquivo hosts." 'CLEAN'
        }
        $nonCommentHosts = Get-Content -Path $hostsPath -ErrorAction SilentlyContinue | Where-Object {
            $t = $_.Trim()
            $t -and (-not $t.StartsWith('#')) -and ($t -notmatch '^(127\.0\.0\.1|::1)\s+localhost(\s|$)')
        }
        if ($nonCommentHosts) {
            Write-Log "AVISO: Existem $($nonCommentHosts.Count) entrada(s) personalizada(s) no arquivo hosts:" 'WARN'
            foreach ($hl in ($nonCommentHosts | Select-Object -First 8)) { Write-Log "   | $hl" 'WARN' }
        }
    } catch {
        Write-Log "Erro ao verificar arquivo hosts: $($_.Exception.Message)" 'WARN'
    }
}

# Auditoria de Proxy (WinINET em HKLM, HKU\<SID>, e WinHTTP)
try {
    $lmKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
    foreach ($lmSub in @(
        'SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings',
        'SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings'
    )) {
        $inetLm = $lmKey.OpenSubKey($lmSub, $false)
        if ($inetLm) {
            $pEn = $inetLm.GetValue('ProxyEnable', 0)
            $pSrv = [string]$inetLm.GetValue('ProxyServer', '')
            $pPac = [string]$inetLm.GetValue('AutoConfigURL', '')
            if ([int]$pEn -eq 1 -or $pPac) {
                Write-Log "AVISO Proxy detectado em HKLM\$lmSub -> ProxyEnable=$pEn | ProxyServer='$pSrv' | AutoConfigURL='$pPac'" 'WARN'
            }
            $inetLm.Dispose()
        }
    }
    $lmKey.Dispose()
} catch {}

foreach ($sid in $mountedSids) {
    if ($sid -notlike 'S-1-5-21-*') { continue }
    try {
        $uKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users, [Microsoft.Win32.RegistryView]::Registry64)
        foreach ($uSub in @(
            "$sid\Software\Microsoft\Windows\CurrentVersion\Internet Settings",
            "$sid\Software\Policies\Microsoft\Windows\CurrentVersion\Internet Settings"
        )) {
            $inet = $uKey.OpenSubKey($uSub, $false)
            if ($inet) {
                $pEnable = $inet.GetValue('ProxyEnable', 0)
                $pServer = [string]$inet.GetValue('ProxyServer', '')
                $pacUrl  = [string]$inet.GetValue('AutoConfigURL', '')
                if ([int]$pEnable -eq 1 -or $pacUrl) {
                    Write-Log "AVISO Proxy detectado em HKU\$uSub -> ProxyEnable=$pEnable | ProxyServer='$pServer' | AutoConfigURL='$pacUrl'" 'WARN'
                }
                $inet.Dispose()
            }
        }
        $uKey.Dispose()
    } catch {}
}

$winhttpOut = & netsh.exe winhttp show proxy 2>&1 | Out-String
if ($winhttpOut -match 'Servidor Proxy|Proxy Server') {
    if ($winhttpOut -notmatch 'Acesso direto|Direct access') {
        Write-Log ("AVISO WinHTTP Proxy configurado: " + ($winhttpOut.Trim() -replace '\r?\n', ' | ')) 'WARN'
    }
}

# Auditoria de DNS local 127.0.0.1
try {
    if (Get-Command Get-DnsClientServerAddress -ErrorAction SilentlyContinue) {
        $loopDns = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses -contains '127.0.0.1' }
        if ($loopDns) {
            Write-Log "AVISO: Adaptador(es) usando DNS 127.0.0.1: $(($loopDns.InterfaceAlias) -join ', ')" 'WARN'
        }
    }
} catch {}

# Flush DNS & Notificacao de Politicas
try { [void][VeyonNativeHelper]::DnsFlushResolverCache() } catch {}
& ipconfig.exe /flushdns *>$null
try {
    [void][VeyonNativeHelper]::RefreshPolicyEx($true, 1)
    [void][VeyonNativeHelper]::RefreshPolicyEx($false, 1)
    [UIntPtr]$res = [UIntPtr]::Zero
    [void][VeyonNativeHelper]::SendMessageTimeoutW([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, 'Policy', 0x000A, 200, [ref]$res)
} catch {}

try {
    $gpProc = Start-Process -FilePath 'gpupdate.exe' -ArgumentList '/target:computer /force' -WindowStyle Hidden -PassThru -ErrorAction SilentlyContinue
    if ($gpProc) {
        if (-not $gpProc.WaitForExit(15000)) {
            try { $gpProc.Kill() } catch {}
            Write-Log "gpupdate excedeu 15s (rede sem DC?) e foi ignorado." 'WARN'
        }
    }
} catch {}

# Segunda passada nos navegadores (caso o Edge Startup Boost tenha reaberto durante a limpeza)
$respawned = Stop-AllBrowsers
if ($respawned -gt 0) {
    Write-Log "Segunda passada encerrou $respawned processo(s) de navegador que reabriram." 'CLEAN'
}

# ============================================================================
# [7/7] REINICIAR VEYONSERVICE E TESTAR CONECTIVIDADE REAL
# ============================================================================
Write-Log "" 'HEAD'
Write-Log "[7/7] Finalizando servico Veyon e testando conectividade..." 'HEAD'

# Limpar sobras .old_* da pasta de plugins se desbloqueadas
$pluginDir = 'C:\Program Files\Veyon\plugins'
if (Test-Path $pluginDir) {
    Get-ChildItem -Path $pluginDir -Filter '*.old_*' -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
    }
    $dllPath = Join-Path $pluginDir 'internetcontrol.dll'
    if (Test-Path $dllPath) {
        $dllInfo = Get-Item $dllPath
        Write-Log "Plugin presente: $dllPath ($($dllInfo.Length) bytes, $($dllInfo.LastWriteTime))"
    } else {
        Write-Log "Plugin internetcontrol.dll NAO esta presente em $pluginDir." 'WARN'
    }
}

if ($veyonWasPresent -and ($veyonWasRunning -or $veyonSvc.StartType -eq 'Automatic')) {
    try {
        Start-Service -Name 'VeyonService' -ErrorAction Stop
        Write-Log "VeyonService iniciado com sucesso." 'OK'
    } catch {
        Write-Log "Falha ao iniciar VeyonService: $($_.Exception.Message)" 'WARN'
    }
}

# Testes de conectividade
$dnsOk = $false
foreach ($testHost in @('www.google.com', 'www.microsoft.com')) {
    try {
        $ips = [System.Net.Dns]::GetHostAddresses($testHost)
        if ($ips -and $ips.Count -gt 0) {
            $dnsOk = $true
            Write-Log "Teste DNS ($testHost): OK -> $($ips[0].IPAddressToString)" 'OK'
            break
        }
    } catch {}
}
if (-not $dnsOk) {
    Write-Log "Teste DNS: FALHOU (verifique cabo/Wi-Fi, gateway ou servidor DNS)." 'ERR'
}

$tcpOk = $false
foreach ($targetIp in @('1.1.1.1', '8.8.8.8')) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $ar = $client.BeginConnect($targetIp, 443, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne(3000, $false) -and $client.Connected) {
            $client.EndConnect($ar)
            $tcpOk = $true
            Write-Log "Teste TCP porta 443 ($targetIp): OK" 'OK'
            break
        }
    } catch {} finally {
        $client.Close()
    }
}
if (-not $tcpOk) {
    Write-Log "Teste TCP porta 443: FALHOU (pode haver proxy obrigatorio, firewall de terceiros ou sem gateway)." 'ERR'
}

$httpOk = $false
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [System.Net.WebRequest]::Create('http://www.msftconnecttest.com/connecttest.txt')
    $req.Timeout = 5000
    $resp = $req.GetResponse()
    $resp.Close()
    $httpOk = $true
    Write-Log "Teste HTTP externo: OK" 'OK'
} catch {
    Write-Log "Teste HTTP externo: $($_.Exception.Message)" 'WARN'
}

Write-Log "" 'HEAD'
Write-Log "========================================================================" 'HEAD'
if ($dnsOk -and $tcpOk) {
    Write-Log "CONCLUSAO: Bloqueios removidos e comunicacao externa FUNCIONANDO!" 'OK'
} elseif ($remainingPolicies.Count -eq 0) {
    Write-Log "CONCLUSAO: Bloqueios do plugin foram removidos, mas o teste de rede falhou." 'WARN'
    Write-Log "Verifique os alertas acima (Proxy, Firewall externo, GPO ou cabo/Wi-Fi)." 'WARN'
} else {
    Write-Log "CONCLUSAO: Restaram politicas bloqueadas no registro (veja os erros acima)." 'ERR'
}
Write-Log "IMPORTANTE: Se o Veyon Master do professor ainda estiver aberto com o botao" 'WARN'
Write-Log "'Bloquear Tudo' ou 'Sites Permitidos' ativado para este PC, clique em" 'WARN'
Write-Log "'Liberar Internet' no PC do professor antes de usar a maquina normalmente." 'WARN'
Write-Log "Log salvo em: $LogFile" 'HEAD'
Write-Log "========================================================================" 'HEAD'

exit 0
