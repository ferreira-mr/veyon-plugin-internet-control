param(
    [switch]$RestoreFirewallToOff
)

$ErrorActionPreference = 'Stop'
$LogDirectory = Join-Path $env:ProgramData 'VeyonInternetControl'
$Stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$BackupDirectory = Join-Path $LogDirectory "rollback_$Stamp"
$LogPath = Join-Path $LogDirectory 'restauracao_windows.log'
$Failures = [System.Collections.Generic.List[string]]::new()
$Warnings = [System.Collections.Generic.List[string]]::new()
$ServiceWasRunning = $false
$PluginState = $null

$Principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Execute restaurar_windows_aluno.ps1 em um PowerShell aberto como Administrador.'
}

New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null

function Write-RestoreLog {
    param([string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')

    $Line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -LiteralPath $LogPath -Value $Line -Encoding UTF8
    Write-Host $Line
    if ($Level -eq 'ERROR') { $Failures.Add($Message) }
    elseif ($Level -eq 'WARN') { $Warnings.Add($Message) }
}

function Get-RegistryBaseKey {
    param([string]$HiveName, [int]$ViewNumber)

    $Hive = switch ($HiveName) {
        'HKLM' { [Microsoft.Win32.RegistryHive]::LocalMachine }
        'HKU' { [Microsoft.Win32.RegistryHive]::Users }
        default { throw "Hive de Registro não permitido: $HiveName" }
    }
    $View = if ($ViewNumber -eq 32) { [Microsoft.Win32.RegistryView]::Registry32 } else { [Microsoft.Win32.RegistryView]::Registry64 }
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, $View)
}

function Remove-RegistryTree {
    param([string]$HiveName, [int]$ViewNumber, [string]$Path)

    $Separator = $Path.LastIndexOf('\')
    if ($Separator -le 0 -or $Separator -ge ($Path.Length - 1)) { throw "Caminho de Registro inválido: $Path" }
    $ParentPath = $Path.Substring(0, $Separator)
    $Leaf = $Path.Substring($Separator + 1)
    $BaseKey = Get-RegistryBaseKey -HiveName $HiveName -ViewNumber $ViewNumber
    try {
        $ParentKey = $BaseKey.OpenSubKey($ParentPath, $true)
        if ($ParentKey) {
            try { $ParentKey.DeleteSubKeyTree($Leaf, $false) }
            finally { $ParentKey.Close() }
        }
    }
    finally { $BaseKey.Close() }
}

function Set-BackupRegistryValue {
    param([Microsoft.Win32.RegistryKey]$Key, [pscustomobject]$ValueEntry)

    $Bytes = [Convert]::FromBase64String([string]$ValueEntry.data)
    $Kind = [Enum]::ToObject([Microsoft.Win32.RegistryValueKind], [int]$ValueEntry.type)
    $Value = $Bytes
    switch ([int]$ValueEntry.type) {
        1 { $Value = [Text.Encoding]::Unicode.GetString($Bytes).TrimEnd([char[]]@([char]0)) }
        2 { $Value = [Text.Encoding]::Unicode.GetString($Bytes).TrimEnd([char[]]@([char]0)) }
        4 { if ($Bytes.Length -lt 4) { throw "DWORD inválido no backup: $($ValueEntry.name)" }; $Value = [BitConverter]::ToInt32($Bytes, 0) }
        7 {
            $Text = [Text.Encoding]::Unicode.GetString($Bytes)
            $Value = [string[]]@($Text.Split([char[]]@([char]0), [StringSplitOptions]::RemoveEmptyEntries))
        }
        11 { if ($Bytes.Length -lt 8) { throw "QWORD inválido no backup: $($ValueEntry.name)" }; $Value = [BitConverter]::ToInt64($Bytes, 0) }
    }
    $Key.SetValue([string]$ValueEntry.name, $Value, $Kind)
}

function Restore-BackupRegistryValues {
    param([Microsoft.Win32.RegistryKey]$Key, [object[]]$Values)

    foreach ($ValueEntry in @($Values)) {
        Set-BackupRegistryValue -Key $Key -ValueEntry $ValueEntry
    }
}

function Get-InternetControlState {
    $Result = [ordered]@{ OriginalPolicyBackup = $null; FirewallEnabledByPlugin = 0 }
    foreach ($ViewNumber in @(64, 32)) {
        $BaseKey = Get-RegistryBaseKey -HiveName 'HKLM' -ViewNumber $ViewNumber
        try {
            $StateKey = $BaseKey.OpenSubKey('SOFTWARE\VeyonInternetControl', $false)
            if (-not $StateKey) { continue }
            try {
                $Marker = $StateKey.GetValue('FirewallEnabledByPlugin', $null)
                if ($null -ne $Marker) { $Result.FirewallEnabledByPlugin = [int]$Marker }
                $Backup = $StateKey.GetValue('OriginalPolicyBackup', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                if ($null -ne $Backup -and $null -eq $Result.OriginalPolicyBackup) {
                    if ($Backup -is [byte[]]) { $Result.OriginalPolicyBackup = $Backup }
                    elseif ($Backup -is [string]) { $Result.OriginalPolicyBackup = [Convert]::FromBase64String($Backup) }
                }
            }
            finally { $StateKey.Close() }
        }
        finally { $BaseKey.Close() }
    }
    return [pscustomobject]$Result
}

function Restore-InternetControlPolicies {
    param([byte[]]$EncodedBackup)

    if (-not $EncodedBackup -or $EncodedBackup.Length -eq 0) {
        $PluginPolicyBackupStatus = 'Missing'
        Write-RestoreLog 'O plugin não deixou backup das políticas de navegação. As políticas existentes serão preservadas para não apagar configurações de domínio ou anteriores.' 'WARN'
        return $false
    }

    try {
        $JsonText = [Text.Encoding]::UTF8.GetString($EncodedBackup)
        $Entries = @(ConvertFrom-Json -InputObject $JsonText -ErrorAction Stop)
        if ($Entries.Count -eq 0) { throw 'O backup de políticas está vazio.' }
    }
    catch {
        $PluginPolicyBackupStatus = 'Invalid'
        Write-RestoreLog "Backup de políticas do plugin inválido; as políticas serão preservadas: $($_.Exception.Message)" 'ERROR'
        return $false
    }

    $ChromiumRoots = @(
        'SOFTWARE\Policies\Microsoft\Edge',
        'SOFTWARE\Policies\Google\Chrome',
        'SOFTWARE\Policies\BraveSoftware\Brave',
        'SOFTWARE\Policies\Opera',
        'SOFTWARE\Policies\Opera Software\Opera',
        'SOFTWARE\Policies\Opera Software\Opera GX'
    )
    $ListNames = @('URLBlocklist', 'URLBlacklist', 'URLAllowlist', 'URLWhitelist')
    $BrowserValueNames = @(
        'StartupBoostEnabled', 'BackgroundModeEnabled', 'GuidedSwitchEnabled',
        'ImplicitSignInEnabled', 'NonMicrosoftAccountSignInEnabled', 'BrowserAddProfileEnabled',
        'BrowserGuestModeEnabled', 'InPrivateModeAvailability', 'IncognitoModeAvailability',
        'QuicAllowed', 'BuiltInDnsClientEnabled', 'BrowserSignin', 'NonRemovableProfileEnabled'
    )
    $Touched = 0
    $HadErrors = $false
    $HadSkippedEntries = $false

    foreach ($Entry in $Entries) {
        $HiveName = [string]$Entry.hive
        $ViewNumber = [int]$Entry.view
        $Path = [string]$Entry.path
        if ($HiveName -notin @('HKLM', 'HKU') -or $ViewNumber -notin @(32, 64) -or -not $Path) { continue }

        $RelativePath = $Path
        if ($HiveName -eq 'HKU') {
            if ($RelativePath -notmatch '^S-1-5-21-[0-9-]+\\(.+)$') { continue }
            $RelativePath = $Matches[1]
            $Sid = $Path.Substring(0, $Path.IndexOf('\'))
            if (-not (Test-Path -LiteralPath "Registry::HKEY_USERS\$Sid")) {
                Write-RestoreLog "Hive do usuário $Sid não está carregado. A restauração dessa política será tentada pelo backup do perfil; confira após o próximo logon." 'WARN'
                $HadSkippedEntries = $true
                continue
            }
        }

        $IsListPath = $false
        foreach ($Root in $ChromiumRoots) {
            foreach ($ListName in $ListNames) {
                if ($RelativePath.Equals("$Root\$ListName", [StringComparison]::OrdinalIgnoreCase)) { $IsListPath = $true; break }
            }
            if ($IsListPath) { break }
        }
        if ($RelativePath -in @('SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter\Block', 'SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter\Exceptions')) {
            $IsListPath = $true
        }

        $IsChromiumRoot = $false
        foreach ($Root in $ChromiumRoots) {
            if ($RelativePath.Equals($Root, [StringComparison]::OrdinalIgnoreCase)) { $IsChromiumRoot = $true; break }
        }
        $IsFirefoxRoot = $RelativePath.Equals('SOFTWARE\Policies\Mozilla\Firefox', [StringComparison]::OrdinalIgnoreCase)
        if (-not $IsListPath -and -not $IsChromiumRoot -and -not $IsFirefoxRoot) { continue }

        try {
            $BaseKey = Get-RegistryBaseKey -HiveName $HiveName -ViewNumber $ViewNumber
            try {
                if ($IsListPath) {
                    Remove-RegistryTree -HiveName $HiveName -ViewNumber $ViewNumber -Path $Path
                    if ([bool]$Entry.exists) {
                        $Key = $BaseKey.CreateSubKey($Path)
                        if (-not $Key) { throw "Não foi possível recriar $HiveName\$Path." }
                        try { Restore-BackupRegistryValues -Key $Key -Values @($Entry.values) }
                        finally { $Key.Close() }
                    }
                }
                else {
                    $Key = $BaseKey.OpenSubKey($Path, $true)
                    if (-not $Key -and @($Entry.values).Count -gt 0) { $Key = $BaseKey.CreateSubKey($Path) }
                    if ($Key) {
                        try {
                            $NamesToRemove = if ($IsFirefoxRoot) { @('DisablePrivateBrowsing') } else { $BrowserValueNames }
                            foreach ($Name in $NamesToRemove) { $Key.DeleteValue($Name, $false) }
                            Restore-BackupRegistryValues -Key $Key -Values @($Entry.values)
                        }
                        finally { $Key.Close() }
                    }
                    if (-not [bool]$Entry.exists) {
                        $EmptyKey = $BaseKey.OpenSubKey($Path, $false)
                        if ($EmptyKey) {
                            $IsEmpty = $EmptyKey.GetValueNames().Count -eq 0 -and $EmptyKey.GetSubKeyNames().Count -eq 0
                            $EmptyKey.Close()
                            if ($IsEmpty) { Remove-RegistryTree -HiveName $HiveName -ViewNumber $ViewNumber -Path $Path }
                        }
                    }
                }
                $Touched++
            }
            finally { $BaseKey.Close() }
        }
        catch {
            $HadErrors = $true
            Write-RestoreLog "Falha ao restaurar política em $HiveName\$Path (vista $ViewNumber): $($_.Exception.Message)" 'ERROR'
        }
    }

    if ($HadErrors) {
        return $false
    }
    if ($HadSkippedEntries) {
        return $false
    }
    Write-RestoreLog "Políticas de navegação do plugin restauradas a partir do backup ($Touched entradas)."
    return $true
}

function Remove-PluginHostsEntries {
    $HostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if (-not (Test-Path -LiteralPath $HostsPath -PathType Leaf)) { return }
    $Encoding = [Text.UTF8Encoding]::new($false)
    $Text = [IO.File]::ReadAllText($HostsPath, $Encoding)
    $StartMarker = '# --- VEYON INTERNET CONTROL START ---'
    $EndMarker = '# --- VEYON INTERNET CONTROL END ---'
    $Start = $Text.IndexOf($StartMarker, [StringComparison]::Ordinal)
    $End = $Text.IndexOf($EndMarker, [StringComparison]::Ordinal)
    if ($Start -ge 0 -and $End -ge $Start) {
        Copy-Item -LiteralPath $HostsPath -Destination (Join-Path $BackupDirectory 'hosts_before.txt') -Force
        $Text = $Text.Remove($Start, ($End + $EndMarker.Length) - $Start)
        [IO.File]::WriteAllText($HostsPath, $Text, $Encoding)
        Write-RestoreLog 'Entradas marcadas do plugin removidas do arquivo hosts.'
    }
}

function Remove-PluginFirewallRules {
    foreach ($RuleName in @('Veyon_Internet_Block_v4', 'Veyon_Internet_Block_v6', 'Veyon_Internet_Block', 'Veyon_Internet_AllowVeyon')) {
        & netsh.exe advfirewall firewall delete rule "name=$RuleName" *> $null
    }
    Write-RestoreLog 'Regras de firewall nomeadas pelo plugin removidas.'
}

function Restore-PluginFirewallState {
    param([int]$FirewallEnabledByPlugin)

    if ($FirewallEnabledByPlugin -ne 1) { return }
    if ($RestoreFirewallToOff) {
        try {
            if (Get-Command Set-NetFirewallProfile -ErrorAction SilentlyContinue) {
                Set-NetFirewallProfile -Profile Domain, Private, Public -Enabled False -ErrorAction Stop
            }
            else {
                & netsh.exe advfirewall set allprofiles state off *> $null
                if ($LASTEXITCODE -ne 0) { throw 'netsh não conseguiu alterar o estado do firewall.' }
            }
            Write-RestoreLog 'Firewall definido como desligado nos três perfis, conforme solicitado pelo parâmetro -RestoreFirewallToOff.' 'WARN'
        }
        catch { Write-RestoreLog "Não foi possível restaurar o firewall para desligado: $($_.Exception.Message)" 'ERROR' }
    }
    else {
        Write-RestoreLog 'O plugin registrou que ativou o Firewall, mas não salvou o estado original de cada perfil. Mantive o Firewall ligado por segurança. Para desligar os três perfis como fazia a rotina antiga, rode novamente com -RestoreFirewallToOff.' 'WARN'
    }
}

function Remove-ClassroomTasksAndFiles {
    $TaskNames = @('VeyonClassroomMonitorWifi', 'VeyonClassroomReconnectWifi', 'VeyonClassroomMaintainBrightness')
    try {
        foreach ($Task in (Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
            $_.TaskName -in $TaskNames -or $_.TaskName -like 'VeyonClassroomDdcBrightness_*'
        })) {
            Stop-ScheduledTask -TaskName $Task.TaskName -TaskPath $Task.TaskPath -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $Task.TaskName -TaskPath $Task.TaskPath -Confirm:$false -ErrorAction Stop
            Write-RestoreLog "Tarefa removida: $($Task.TaskPath)$($Task.TaskName)"
        }
    }
    catch { Write-RestoreLog "Falha ao remover tarefa de manutenção da sala: $($_.Exception.Message)" 'ERROR' }

    $ClassroomDirectory = Join-Path $env:ProgramData 'VeyonClassroom'
    foreach ($FileName in @('monitorar_wifi_sala.ps1', 'reconectar_wifi.ps1', 'manter_brilho.ps1', 'manter_brilho_ddc.ps1')) {
        $Path = Join-Path $ClassroomDirectory $FileName
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
            Write-RestoreLog "Script de manutenção removido: $Path"
        }
    }
}

function Restore-WindowsWifiList {
    $Commands = @(
        [pscustomobject]@{ Arguments = @('delete', 'filter', 'permission=allow', 'ssid=WIFI_CE368_SENAI', 'networktype=infrastructure') },
        [pscustomobject]@{ Arguments = @('delete', 'filter', 'permission=block', 'ssid=WIFI_CE368_SENAI', 'networktype=infrastructure') },
        [pscustomobject]@{ Arguments = @('delete', 'filter', 'permission=denyall', 'networktype=infrastructure') },
        [pscustomobject]@{ Arguments = @('delete', 'filter', 'permission=denyall', 'networktype=adhoc') },
        [pscustomobject]@{ Arguments = @('set', 'blockednetworks', 'display=show') }
    )
    foreach ($Command in $Commands) {
        $Arguments = $Command.Arguments
        $null = & netsh.exe wlan @Arguments 2>&1
        if ($LASTEXITCODE -ne 0 -and $Arguments[0] -eq 'set') {
            Write-RestoreLog 'Não foi possível restaurar a exibição padrão do Wi-Fi. Confira o serviço WLAN e netsh wlan show filters.' 'ERROR'
        }
    }
    Write-RestoreLog 'Filtros de Wi-Fi criados pelo perfil removidos; os perfis de rede salvos não foram apagados.'
}

function Remove-InternetControlState {
    param([bool]$KeepPolicyBackup)

    foreach ($ViewNumber in @(64, 32)) {
        $BaseKey = Get-RegistryBaseKey -HiveName 'HKLM' -ViewNumber $ViewNumber
        try {
            $StateKey = $BaseKey.OpenSubKey('SOFTWARE\VeyonInternetControl', $true)
            if (-not $StateKey) { continue }
            try {
                if ($KeepPolicyBackup) {
                    if ($StateKey.GetValueNames() -contains 'OriginalPolicyBackup') {
                        foreach ($Name in @($StateKey.GetValueNames())) {
                            if ($Name -ne 'OriginalPolicyBackup') { $StateKey.DeleteValue($Name, $false) }
                        }
                        Write-RestoreLog "Backup de políticas mantido em HKLM\SOFTWARE\VeyonInternetControl (vista $ViewNumber) para permitir nova tentativa." 'WARN'
                    }
                    else {
                        $StateKey.Close()
                        $StateKey = $null
                        $SoftwareKey = $BaseKey.OpenSubKey('SOFTWARE', $true)
                        if ($SoftwareKey) {
                            try { $SoftwareKey.DeleteSubKeyTree('VeyonInternetControl', $false) }
                            finally { $SoftwareKey.Close() }
                        }
                    }
                }
                else {
                    $StateKey.Close()
                    $StateKey = $null
                    $SoftwareKey = $BaseKey.OpenSubKey('SOFTWARE', $true)
                    if ($SoftwareKey) {
                        try { $SoftwareKey.DeleteSubKeyTree('VeyonInternetControl', $false) }
                        finally { $SoftwareKey.Close() }
                    }
                    Write-RestoreLog "Estado do plugin removido do Registro (vista $ViewNumber)."
                }
            }
            finally { if ($StateKey) { $StateKey.Close() } }
        }
        finally { $BaseKey.Close() }
    }
}

function Backup-CurrentState {
    New-Item -Path $BackupDirectory -ItemType Directory -Force | Out-Null
    foreach ($FileName in @(
        'perfil_sala_backup.json', 'AppLocker_original.xml', 'servicos_sala_backup.json',
        'dispositivos_bluetooth_backup.json', 'politica_senha_backup.json',
        'brilho_original_backup.json', 'papel-de-parede_backup.json',
        'perfil_desempenho_backup.json', 'bloqueia-wifi_backup.json', 'apps_instalacao_backup.json'
    )) {
        $Source = Join-Path $LogDirectory $FileName
        if (Test-Path -LiteralPath $Source -PathType Leaf) {
            Copy-Item -LiteralPath $Source -Destination (Join-Path $BackupDirectory $FileName) -Force
        }
    }

    foreach ($ViewNumber in @(64, 32)) {
        $StateFile = Join-Path $BackupDirectory "VeyonInternetControl_$ViewNumber.reg"
        & reg.exe export 'HKLM\SOFTWARE\VeyonInternetControl' $StateFile /y "/reg:$ViewNumber" *> $null
    }
    $WifiFile = Join-Path $BackupDirectory 'wifi_filters_before.txt'
    & netsh.exe wlan show filters 2>&1 | Set-Content -LiteralPath $WifiFile -Encoding UTF8
    $FirewallFile = Join-Path $BackupDirectory 'firewall_before.wfw'
    & netsh.exe advfirewall export $FirewallFile *> $null
    Write-RestoreLog "Cópia do estado e dos backups existentes salva em $BackupDirectory."
}

function Invoke-ProfileRestore {
    param([string]$ScriptPath, [string[]]$Arguments)

    $PowerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $ChildArguments = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath) + $Arguments
    & $PowerShellPath @ChildArguments
    if ($LASTEXITCODE -ne 0) { Write-RestoreLog "Script de restauração terminou com código $LASTEXITCODE`: $ScriptPath" 'ERROR'; return $false }
    return $true
}

Write-Host 'Este procedimento restaura backups do perfil, remove filtros/políticas do plugin e tira a DLL do diretório do Veyon.'
Write-Host 'Ele mantém logs e cópias de segurança na pasta ProgramData\VeyonInternetControl.'
$Confirmation = Read-Host 'Digite RESTAURAR para continuar'
if ($Confirmation -cne 'RESTAURAR') {
    Write-Host 'Restauração cancelada; nenhuma alteração foi feita.'
    exit 1
}

Backup-CurrentState

try {
    $Service = Get-Service -Name 'VeyonService' -ErrorAction SilentlyContinue
    if ($Service) {
        $ServiceWasRunning = $Service.Status -eq 'Running'
        if ($ServiceWasRunning) {
            Stop-Service -Name 'VeyonService' -Force -ErrorAction Stop
            $Service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(20))
            Write-RestoreLog 'Serviço VeyonService parado para retirar a DLL do plugin.'
        }
    }
    foreach ($ProcessName in @('veyon-server', 'veyon-worker', 'veyon-service')) {
        Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
}
catch { Write-RestoreLog "Falha ao parar processos do Veyon: $($_.Exception.Message)" 'ERROR' }

$RemainingVeyonProcesses = @(Get-Process -Name 'veyon-server', 'veyon-worker' -ErrorAction SilentlyContinue)
 $ServiceAfterStop = Get-Service -Name 'VeyonService' -ErrorAction SilentlyContinue
if ($RemainingVeyonProcesses.Count -gt 0 -or ($ServiceAfterStop -and $ServiceAfterStop.Status -eq 'Running')) {
    Write-RestoreLog 'O processo do Veyon Server ainda está ativo. A restauração foi interrompida para evitar alterações enquanto o plugin pode estar em uso; reinicie o Windows e execute novamente.' 'ERROR'
    exit 2
}

$WifiLockBackup = Join-Path $LogDirectory 'bloqueia-wifi_backup.json'
$WifiLockScript = Join-Path $PSScriptRoot 'bloqueia-wifi.ps1'
if (Test-Path -LiteralPath $WifiLockBackup -PathType Leaf) {
    if (Test-Path -LiteralPath $WifiLockScript -PathType Leaf) {
        [void](Invoke-ProfileRestore -ScriptPath $WifiLockScript -Arguments @('-Mode', 'Restore'))
    }
    else { Write-RestoreLog 'Há backup do bloqueio de Wi-Fi, mas bloqueia-wifi.ps1 não está ao lado deste script.' 'ERROR' }
}

$AppPolicyBackup = Join-Path $LogDirectory 'apps_instalacao_backup.json'
$AppPolicyScript = Join-Path $PSScriptRoot 'liberar_apps_bloquear_instalacao.ps1'
if (Test-Path -LiteralPath $AppPolicyBackup -PathType Leaf) {
    if (Test-Path -LiteralPath $AppPolicyScript -PathType Leaf) {
        [void](Invoke-ProfileRestore -ScriptPath $AppPolicyScript -Arguments @('-Mode', 'Restore'))
    }
    else { Write-RestoreLog 'Há backup das políticas de aplicativos, mas liberar_apps_bloquear_instalacao.ps1 não está ao lado deste script.' 'ERROR' }
}

$ProfileBackup = Join-Path $LogDirectory 'perfil_sala_backup.json'
$ProfileScript = Join-Path $PSScriptRoot 'perfil_sala_aluno.ps1'
if (Test-Path -LiteralPath $ProfileBackup -PathType Leaf) {
    if (Test-Path -LiteralPath $ProfileScript -PathType Leaf) {
        [void](Invoke-ProfileRestore -ScriptPath $ProfileScript -Arguments @('-Restore'))
    }
    else { Write-RestoreLog 'Há backup do perfil da sala, mas perfil_sala_aluno.ps1 não está ao lado deste script. Copie-o para cá e repita a restauração.' 'ERROR' }
}
else { Write-RestoreLog 'Não há backup do perfil da sala; políticas antigas sem snapshot não podem ser reconstruídas automaticamente.' 'WARN' }

$PerformanceBackup = Join-Path $LogDirectory 'perfil_desempenho_backup.json'
$PerformanceScript = Join-Path $PSScriptRoot 'otimizar_desempenho_aluno.ps1'
if (Test-Path -LiteralPath $PerformanceBackup -PathType Leaf) {
    if (Test-Path -LiteralPath $PerformanceScript -PathType Leaf) {
        [void](Invoke-ProfileRestore -ScriptPath $PerformanceScript -Arguments @('-Restore'))
    }
    else { Write-RestoreLog 'Há backup do OneDrive/desempenho, mas otimizar_desempenho_aluno.ps1 não está ao lado deste script.' 'ERROR' }
}

try { Remove-ClassroomTasksAndFiles } catch { Write-RestoreLog "Falha ao remover tarefas/arquivos da sala: $($_.Exception.Message)" 'ERROR' }
try { Restore-WindowsWifiList } catch { Write-RestoreLog "Falha ao liberar os filtros Wi-Fi: $($_.Exception.Message)" 'ERROR' }

try {
    $PluginState = Get-InternetControlState
    $PluginPolicyBackupRestored = Restore-InternetControlPolicies -EncodedBackup $PluginState.OriginalPolicyBackup
}
catch {
    $PluginPolicyBackupRestored = $false
    Write-RestoreLog "Erro ao restaurar as políticas originais do plugin: $($_.Exception.Message)" 'ERROR'
}

try { Remove-PluginHostsEntries } catch { Write-RestoreLog "Falha ao limpar entradas marcadas no hosts: $($_.Exception.Message)" 'ERROR' }
try { Remove-PluginFirewallRules } catch { Write-RestoreLog "Falha ao remover regras de firewall: $($_.Exception.Message)" 'ERROR' }
try { Restore-PluginFirewallState -FirewallEnabledByPlugin ([int]$PluginState.FirewallEnabledByPlugin) }
catch { Write-RestoreLog "Falha ao restaurar estado de firewall: $($_.Exception.Message)" 'ERROR' }

$PluginDllPaths = [System.Collections.Generic.List[string]]::new()
if ($env:ProgramFiles) { $PluginDllPaths.Add((Join-Path $env:ProgramFiles 'Veyon\plugins\internetcontrol.dll')) }
$ProgramFilesX86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
if ($ProgramFilesX86) { $PluginDllPaths.Add((Join-Path $ProgramFilesX86 'Veyon\plugins\internetcontrol.dll')) }
foreach ($PluginDll in @($PluginDllPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })) {
    try {
        $Architecture = if ($PluginDll -like '*Program Files (x86)*') { 'x86' } else { 'x64' }
        $SavedDll = Join-Path $BackupDirectory "internetcontrol_$Architecture.dll"
        Move-Item -LiteralPath $PluginDll -Destination $SavedDll -Force
        Write-RestoreLog "Plugin removido do Veyon e preservado em $SavedDll."
    }
    catch { Write-RestoreLog "Não foi possível retirar $PluginDll do carregamento do Veyon: $($_.Exception.Message)" 'ERROR' }
}

$KeepPolicyBackup = [bool]($PluginState -and $PluginState.OriginalPolicyBackup) -and (-not $PluginPolicyBackupRestored)
try { Remove-InternetControlState -KeepPolicyBackup:$KeepPolicyBackup }
catch { Write-RestoreLog "Falha ao limpar o estado do plugin no Registro: $($_.Exception.Message)" 'ERROR' }

if ($ServiceWasRunning) {
    try {
        Start-Service -Name 'VeyonService' -ErrorAction Stop
        (Get-Service -Name 'VeyonService').WaitForStatus('Running', [TimeSpan]::FromSeconds(20))
        Write-RestoreLog 'Serviço VeyonService iniciado sem a DLL InternetControl.'
    }
    catch { Write-RestoreLog "Não foi possível iniciar VeyonService: $($_.Exception.Message)" 'ERROR' }
}
else { Write-RestoreLog 'VeyonService estava parado antes da restauração e permaneceu parado.' }

if ($Warnings.Count -gt 0) { Write-Host "Avisos: $($Warnings.Count). Consulte $LogPath." }
if ($Failures.Count -gt 0) {
    Write-Host "Restauração incompleta: $($Failures.Count) erro(s). Cópias e logs preservados em $BackupDirectory."
    exit 2
}
if ($Warnings.Count -gt 0) {
    Write-Host "Reversão executada com avisos; sem todos os backups não é possível garantir uma restauração idêntica. Cópias: $BackupDirectory; log: $LogPath"
}
else { Write-Host "Restauração concluída. Cópias preservadas em $BackupDirectory; log: $LogPath" }
exit 0
