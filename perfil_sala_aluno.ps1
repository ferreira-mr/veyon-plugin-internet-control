param(
    [switch]$AuditOnly,
    [switch]$Restore,
    [ValidateSet('Apply', 'Release', 'Forget', 'Status')][string]$WifiMode = 'Apply',
    [string]$Ssid = 'WIFI_CE368_SENAI'
)

$ErrorActionPreference = 'Stop'

$LogDirectory = Join-Path $env:ProgramData 'VeyonInternetControl'
$LogPath = Join-Path $LogDirectory 'perfil_sala.log'
$WallpaperDirectory = Join-Path $env:ProgramData 'VeyonClassroom'
$WifiWatchdogPath = Join-Path $WallpaperDirectory 'reconectar_wifi.ps1'
$BrightnessWatchdogPath = Join-Path $WallpaperDirectory 'manter_brilho.ps1'
$DdcBrightnessWatchdogPath = Join-Path $WallpaperDirectory 'manter_brilho_ddc.ps1'
$WifiWatchdogTaskName = 'VeyonClassroomReconnectWifi'
$BrightnessWatchdogTaskName = 'VeyonClassroomMaintainBrightness'
$DdcBrightnessTaskPrefix = 'VeyonClassroomDdcBrightness_'
$WallpaperBackupMetadataPath = Join-Path $LogDirectory 'papel-de-parede_backup.json'
$WallpaperReady = $false
$Failures = [System.Collections.Generic.List[string]]::new()
$BackupPath = Join-Path $LogDirectory 'perfil_sala_backup.json'
$AppLockerBackupPath = Join-Path $LogDirectory 'AppLocker_original.xml'
$ServiceBackupPath = Join-Path $LogDirectory 'servicos_sala_backup.json'
$DeviceBackupPath = Join-Path $LogDirectory 'dispositivos_bluetooth_backup.json'
$PasswordBackupPath = Join-Path $LogDirectory 'politica_senha_backup.json'
$BrightnessBackupPath = Join-Path $LogDirectory 'brilho_original_backup.json'
$script:OriginalValues = [System.Collections.ArrayList]::new()
$script:CurrentProfileIdentity = $null
$script:PrimaryRegistryView = if ([Environment]::Is64BitOperatingSystem) { 'Registry64' } else { 'Registry32' }
$script:PolicyBackupValid = $true

New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null

function Write-ProfileLog {
    param([string]$Message, [string]$Level = 'INFO')

    $Line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -LiteralPath $LogPath -Value $Line -Encoding UTF8
    Write-Host $Line
    if ($Level -eq 'ERROR') {
        $Failures.Add($Message)
    }
}

if (Test-Path -LiteralPath $BackupPath) {
    try {
        $SavedValues = Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($SavedValue in @($SavedValues)) {
            [void]$script:OriginalValues.Add($SavedValue)
        }
    }
    catch {
        Write-ProfileLog "Backup de políticas inválido: $($_.Exception.Message)" 'ERROR'
        $script:PolicyBackupValid = $false
    }
}

function Save-OriginalRegistryValue {
    param([string]$Path, [string]$Name, [string]$RegistryView = $script:PrimaryRegistryView)

    $RootName = $null
    $SubKey = $null
    if ($Path -match '^Registry::HKEY_LOCAL_MACHINE\\(.+)$') {
        $RootName = 'HKLM'
        $SubKey = $Matches[1]
    }
    elseif ($Path -match '^Registry::HKEY_USERS\\(.+)$') {
        $RootName = 'HKU'
        $SubKey = $Matches[1]
    }
    else {
        return
    }

    $IdentityKind = $null
    $Identity = $null
    $HiveName = $null
    if ($RootName -eq 'HKU') {
        $SeparatorIndex = $SubKey.IndexOf([char]92)
        if ($SeparatorIndex -lt 0) { return }
        $HiveName = $SubKey.Substring(0, $SeparatorIndex)
        $SubKey = $SubKey.Substring($SeparatorIndex + 1)
        if ($HiveName -match '^S-1-5-21-') {
            $IdentityKind = 'Sid'
            $Identity = $HiveName
        }
        elseif ($script:CurrentProfileIdentity) {
            $IdentityKind = $script:CurrentProfileIdentity.Kind
            $Identity = $script:CurrentProfileIdentity.Value
        }
        else {
            return
        }
    }

    $ViewSuffix = if ($RegistryView -eq 'Registry32') { '|Registry32' } else { '' }
    $UniqueKey = "$RootName|$IdentityKind|$Identity|$SubKey|$Name$ViewSuffix"
    foreach ($Existing in $script:OriginalValues) {
        if ($Existing.UniqueKey -eq $UniqueKey) { return }
    }

    $Hive = if ($RootName -eq 'HKLM') { [Microsoft.Win32.RegistryHive]::LocalMachine } else { [Microsoft.Win32.RegistryHive]::Users }
    $View = [Enum]::Parse([Microsoft.Win32.RegistryView], $RegistryView)
    $BaseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, $View)
    $HivePrefix = if ($RootName -eq 'HKLM') { '' } else { "$HiveName\" }
    $FullSubKey = "$HivePrefix$SubKey"
    $RegistryKey = $BaseKey.OpenSubKey($FullSubKey, $false)
    $Exists = $false
    $ValueType = $null
    $OriginalValue = $null

    if ($RegistryKey) {
        try {
            $Exists = $RegistryKey.GetValueNames() -contains $Name
            if ($Exists) {
                $ValueType = $RegistryKey.GetValueKind($Name).ToString()
                $OriginalValue = $RegistryKey.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                if ($ValueType -eq 'Binary' -or $ValueType -eq 'None') {
                    $OriginalValue = [Convert]::ToBase64String([byte[]]$OriginalValue)
                }
            }
        }
        finally {
            $RegistryKey.Close()
        }
    }
    $BaseKey.Close()

    [void]$script:OriginalValues.Add([pscustomobject]@{
        UniqueKey = $UniqueKey
        RootName = $RootName
        IdentityKind = $IdentityKind
        Identity = $Identity
        SubKey = $SubKey
        Name = $Name
        RegistryView = $RegistryView
        Exists = $Exists
        ValueType = $ValueType
        Value = $OriginalValue
    })
    ConvertTo-Json -InputObject @($script:OriginalValues) -Depth 12 | Set-Content -LiteralPath $BackupPath -Encoding UTF8
}

function Set-RegistryValue {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Value,
        [ValidateSet('DWord', 'String')][string]$Type = 'DWord'
    )

    $RootName = $null
    $SubKey = $null
    if ($Path -match '^Registry::HKEY_LOCAL_MACHINE\\(.+)$') {
        $RootName = 'HKLM'
        $SubKey = $Matches[1]
    }
    elseif ($Path -match '^Registry::HKEY_USERS\\(.+)$') {
        $RootName = 'HKU'
        $SubKey = $Matches[1]
    }
    else {
        throw "Caminho de Registro não suportado: $Path"
    }

    $Views = @($script:PrimaryRegistryView)
    if ([Environment]::Is64BitOperatingSystem) {
        $OtherView = if ($script:PrimaryRegistryView -eq 'Registry64') { 'Registry32' } else { 'Registry64' }
        $Views += $OtherView
    }
    foreach ($ViewName in $Views) {
        Save-OriginalRegistryValue -Path $Path -Name $Name -RegistryView $ViewName
        $Hive = if ($RootName -eq 'HKLM') { [Microsoft.Win32.RegistryHive]::LocalMachine } else { [Microsoft.Win32.RegistryHive]::Users }
        $View = [Enum]::Parse([Microsoft.Win32.RegistryView], $ViewName)
        $BaseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, $View)
        try {
            $RegistryKey = $BaseKey.CreateSubKey($SubKey)
            if (-not $RegistryKey) { throw "Não foi possível abrir a chave $Path" }
            try {
                $Kind = [Enum]::Parse([Microsoft.Win32.RegistryValueKind], $Type)
                $RegistryKey.SetValue($Name, $Value, $Kind)
            }
            finally { $RegistryKey.Close() }
        }
        finally { $BaseKey.Close() }
    }
}

function Save-WallpaperOriginal {
    param([Parameter(Mandatory)][string]$Destination)

    $SavedEntries = @()
    if (Test-Path -LiteralPath $WallpaperBackupMetadataPath) {
        try { $SavedEntries = @(Get-Content -LiteralPath $WallpaperBackupMetadataPath -Raw -Encoding UTF8 | ConvertFrom-Json) }
        catch { throw "Backup de plano de fundo inválido: $($_.Exception.Message)" }
    }
    if ($SavedEntries | Where-Object Destination -eq $Destination) { return }

    $OriginalExists = Test-Path -LiteralPath $Destination -PathType Leaf
    $OriginalCopy = $null
    $OriginalSddl = $null
    if ($OriginalExists) {
        $OriginalCopy = Join-Path $LogDirectory ('papel-de-parede_original_' + [Guid]::NewGuid().ToString('N') + '.bak')
        Copy-Item -LiteralPath $Destination -Destination $OriginalCopy -Force
        $OriginalSddl = (Get-Acl -LiteralPath $Destination).Sddl
    }
    $SavedEntries += [pscustomobject]@{
        Destination = $Destination
        OriginalExists = $OriginalExists
        OriginalCopy = $OriginalCopy
        OriginalSddl = $OriginalSddl
    }
    ConvertTo-Json -InputObject @($SavedEntries) -Depth 5 | Set-Content -LiteralPath $WallpaperBackupMetadataPath -Encoding UTF8
}

function Save-ServiceState {
    param([string]$Name)

    $SavedServices = @{}
    if (Test-Path -LiteralPath $ServiceBackupPath) {
        try {
            $SavedObject = Get-Content -LiteralPath $ServiceBackupPath -Raw | ConvertFrom-Json
            foreach ($Property in $SavedObject.PSObject.Properties) {
                $SavedServices[$Property.Name] = $Property.Value
            }
        }
        catch { throw "Backup de serviços inválido: $($_.Exception.Message)" }
    }

    $Service = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if ($Service -and -not $SavedServices.ContainsKey($Name)) {
        $SavedServices[$Name] = [pscustomobject]@{
            StartType = $Service.StartType.ToString()
            WasRunning = ($Service.Status -eq 'Running')
        }
        ConvertTo-Json -InputObject $SavedServices -Depth 5 | Set-Content -LiteralPath $ServiceBackupPath -Encoding UTF8
    }
}

function Get-EnabledBluetoothDevices {
    if (-not (Get-Command Get-PnpDevice -ErrorAction SilentlyContinue)) { return @() }
    return @(Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue | Where-Object Status -eq 'OK')
}

function Save-BluetoothDeviceState {
    if (Test-Path -LiteralPath $DeviceBackupPath) {
        try { [void](Get-Content -LiteralPath $DeviceBackupPath -Raw -Encoding UTF8 | ConvertFrom-Json); return $true }
        catch {
            Write-ProfileLog "Backup de dispositivos Bluetooth inválido: $($_.Exception.Message)" 'ERROR'
            return $false
        }
    }
    try {
        $EnabledDevices = @(Get-EnabledBluetoothDevices | ForEach-Object InstanceId)
        ConvertTo-Json -InputObject @($EnabledDevices) -Depth 4 | Set-Content -LiteralPath $DeviceBackupPath -Encoding UTF8
        if ($EnabledDevices.Count -eq 0) { Write-ProfileLog 'Nenhum dispositivo Bluetooth ativo foi encontrado.' }
        return $true
    }
    catch {
        Write-ProfileLog "Não foi possível salvar o estado dos dispositivos Bluetooth: $($_.Exception.Message)" 'ERROR'
        return $false
    }
}

function Disable-BluetoothDevices {
    if (-not (Save-BluetoothDeviceState)) { return }
    foreach ($Device in (Get-EnabledBluetoothDevices)) {
        try {
            Disable-PnpDevice -InstanceId $Device.InstanceId -Confirm:$false -ErrorAction Stop
            Write-ProfileLog "Dispositivo Bluetooth desativado: $($Device.FriendlyName)"
        }
        catch { Write-ProfileLog "Não foi possível desativar $($Device.FriendlyName): $($_.Exception.Message)" 'ERROR' }
    }
}

function Get-LocalPasswordPolicy {
    $ExportPath = Join-Path $env:TEMP ('veyon_secpol_' + [Guid]::NewGuid().ToString('N') + '.cfg')
    try {
        & secedit.exe /export /cfg $ExportPath /areas SECURITYPOLICY | Out-Null
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $ExportPath)) {
            throw 'secedit não conseguiu exportar a política local.'
        }
        $PolicyLine = Get-Content -LiteralPath $ExportPath | Where-Object { $_ -match '^\s*MaximumPasswordAge\s*=' } | Select-Object -First 1
        if (-not $PolicyLine -or $PolicyLine -notmatch '=\s*(-?\d+)') { throw 'MaximumPasswordAge não foi encontrado na política exportada.' }
        return [int]$Matches[1]
    }
    finally { Remove-Item -LiteralPath $ExportPath -Force -ErrorAction SilentlyContinue }
}

function Save-PasswordPolicy {
    if (Test-Path -LiteralPath $PasswordBackupPath) { return $true }
    try {
        $Users = @(Get-LocalUser -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{ Name = $_.Name; PasswordNeverExpires = [bool]$_.PasswordNeverExpires }
        })
        $Backup = [pscustomobject]@{
            MaximumPasswordAge = Get-LocalPasswordPolicy
            LocalUsers = $Users
        }
        $Backup | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $PasswordBackupPath -Encoding UTF8
        return $true
    }
    catch {
        Write-ProfileLog "Não foi possível salvar a política de senha original: $($_.Exception.Message)" 'ERROR'
        return $false
    }
}

function Set-NonExpiringLocalPasswords {
    if (-not (Save-PasswordPolicy)) { return }
    & net.exe accounts /maxpwage:unlimited | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-ProfileLog 'Não foi possível desativar a expiração de senhas locais.' 'ERROR' }
    try {
        Get-LocalUser -ErrorAction Stop | Where-Object Enabled | Set-LocalUser -PasswordNeverExpires $true -ErrorAction Stop
        Write-ProfileLog 'Expiração desativada para as contas locais ativas.'
    }
    catch { Write-ProfileLog "Não foi possível atualizar as contas locais: $($_.Exception.Message)" 'ERROR' }
}

function Restore-PasswordPolicy {
    if (-not (Test-Path -LiteralPath $PasswordBackupPath)) { return }
    try {
        $SavedPolicy = Get-Content -LiteralPath $PasswordBackupPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $Age = [int]$SavedPolicy.MaximumPasswordAge
        if ($Age -le 0) { $AgeArgument = 'unlimited' } else { $AgeArgument = [string]$Age }
        & net.exe accounts "/maxpwage:$AgeArgument" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'net accounts não conseguiu restaurar a idade máxima da senha.' }
        foreach ($SavedUser in @($SavedPolicy.LocalUsers)) {
            try { Set-LocalUser -Name ([string]$SavedUser.Name) -PasswordNeverExpires ([bool]$SavedUser.PasswordNeverExpires) -ErrorAction Stop }
            catch { Write-ProfileLog "Não foi possível restaurar a conta local $($SavedUser.Name): $($_.Exception.Message)" 'ERROR' }
        }
        Write-ProfileLog 'Política original de expiração de senhas locais restaurada.'
    }
    catch { Write-ProfileLog "Falha ao restaurar a política de senha: $($_.Exception.Message)" 'ERROR' }
}

function Get-SavedWifiProfileNames {
    $Output = & netsh.exe wlan show profiles 2>&1
    foreach ($Line in $Output) {
        if ([string]$Line -match '^\s*[^:]+:\s+(.+)$') {
            $Name = $Matches[1].Trim()
            if ($Name -and $Name -notmatch '^(?:Group Policy|Política de Grupo)') { $Name }
        }
    }
}

function Remove-OtherWifiProfiles {
    Write-ProfileLog "Removendo perfis Wi-Fi exceto '$Ssid'."
    foreach ($Name in (Get-SavedWifiProfileNames)) {
        if ($Name -cne $Ssid) {
            & netsh.exe wlan delete profile "name=$Name" | Out-Null
            if ($LASTEXITCODE -eq 0) { Write-ProfileLog "Perfil Wi-Fi removido: $Name" }
            else { Write-ProfileLog "Não foi possível remover o perfil Wi-Fi: $Name" 'ERROR' }
        }
    }
}

function Set-ClassroomWifiFilter {
    Remove-OtherWifiProfiles
    & netsh.exe wlan add filter permission=allow "ssid=$Ssid" networktype=infrastructure | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-ProfileLog "Falha ao permitir a rede Wi-Fi '$Ssid'." 'ERROR'; return }
    & netsh.exe wlan add filter permission=denyall networktype=infrastructure | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-ProfileLog 'Falha ao bloquear redes Wi-Fi de infraestrutura.' 'ERROR'; return }
    & netsh.exe wlan add filter permission=denyall networktype=adhoc | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-ProfileLog 'Falha ao bloquear redes Wi-Fi ad hoc.' 'ERROR'; return }
    & netsh.exe wlan set blockednetworks display=hide | Out-Null
    try {
        Save-ServiceState -Name 'WlanSvc'
        Set-Service -Name 'WlanSvc' -StartupType Automatic -ErrorAction Stop
        Start-Service -Name 'WlanSvc' -ErrorAction Stop
        $ProfileOutput = & netsh.exe wlan show profiles "name=$Ssid" 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0) {
            & netsh.exe wlan set profiletype "name=$Ssid" profiletype=all | Out-Null
            if ($LASTEXITCODE -ne 0) { Write-ProfileLog "Não foi possível disponibilizar o perfil '$Ssid' para todos os usuários." 'ERROR' }
            & netsh.exe wlan set profileparameter "name=$Ssid" ConnectionMode=auto autoSwitch=no | Out-Null
            if ($LASTEXITCODE -ne 0) { Write-ProfileLog "Não foi possível configurar a conexão automática do perfil '$Ssid'." 'ERROR' }
            & netsh.exe wlan connect "name=$Ssid" | Out-Null
            if ($LASTEXITCODE -ne 0) { Write-ProfileLog "Não foi possível iniciar a conexão com '$Ssid'. Confira se o perfil e a senha já estão configurados no computador." 'ERROR' }
        }
        else {
            Write-ProfileLog "O perfil '$Ssid' não foi encontrado. Configure-o previamente com a senha do SENAI para que o computador conecte automaticamente." 'ERROR'
        }
        Write-ProfileLog "Wi-Fi restrito à rede '$Ssid' com conexão automática."
    }
    catch { Write-ProfileLog "Falha ao preparar conexão e reconexão automática do Wi-Fi: $($_.Exception.Message)" 'ERROR' }
}

function Set-WifiReconnectTask {
    New-Item -Path $WallpaperDirectory -ItemType Directory -Force | Out-Null
    & icacls.exe $WallpaperDirectory /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-11:(OI)(CI)RX' *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Não foi possível restringir a pasta de reconexão automática.' }
    $EscapedSsid = $Ssid.Replace("'", "''")
    $Watchdog = @"
`$Ssid = '$EscapedSsid'
while (`$true) {
    try {
        `$WifiAdapters = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object {
            `$_.MediaType -match '802\.11|Wireless|Wi-Fi' -or `$_.InterfaceDescription -match '802\.11|Wireless|Wi-Fi'
        })
        foreach (`$Adapter in `$WifiAdapters) {
            if (`$Adapter.Status -eq 'Disabled') {
                Enable-NetAdapter -Name `$Adapter.Name -Confirm:`$false -ErrorAction SilentlyContinue
            }
        }
        `$Connected = Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object {
            `$_.Name -eq `$Ssid -and `$_.IPv4Connectivity -ne 'Disconnected'
        }
        if (-not `$Connected) {
            & netsh.exe wlan connect "name=`$Ssid" | Out-Null
        }
    }
    catch { }
    Start-Sleep -Seconds 15
}
"@
    Set-Content -LiteralPath $WifiWatchdogPath -Value $Watchdog -Encoding UTF8
    & icacls.exe $WifiWatchdogPath /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' '*S-1-5-11:R' *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Não foi possível restringir a alteração do script de reconexão.' }
    $PowerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $Action = New-ScheduledTaskAction -Execute $PowerShellPath -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$WifiWatchdogPath`""
    $StartupTrigger = New-ScheduledTaskTrigger -AtStartup
    $Principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Stop-ScheduledTask -TaskName $WifiWatchdogTaskName -ErrorAction SilentlyContinue
    Register-ScheduledTask -TaskName $WifiWatchdogTaskName -Action $Action -Trigger $StartupTrigger -Principal $Principal -Force | Out-Null
    Start-ScheduledTask -TaskName $WifiWatchdogTaskName
}

function Set-ScreenBrightnessTask {
    New-Item -Path $WallpaperDirectory -ItemType Directory -Force | Out-Null
    $BrightnessWatchdog = @"
while (`$true) {
    try {
        `$Brightness = @(Get-WmiObject -Namespace root\wmi -Class WmiMonitorBrightness -ErrorAction SilentlyContinue)
        `$BrightnessMethods = @(Get-WmiObject -Namespace root\wmi -Class WmiMonitorBrightnessMethods -ErrorAction SilentlyContinue)
        foreach (`$Monitor in `$BrightnessMethods) {
            `$Current = `$Brightness | Where-Object InstanceName -eq `$Monitor.InstanceName | Select-Object -First 1
            if (`$Current -and [int]`$Current.CurrentBrightness -lt 100) { [void]`$Monitor.WmiSetBrightness(0, 100) }
        }
    }
    catch { }
    Start-Sleep -Seconds 15
}
"@
    Set-Content -LiteralPath $BrightnessWatchdogPath -Value $BrightnessWatchdog -Encoding UTF8
    & icacls.exe $BrightnessWatchdogPath /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' '*S-1-5-11:R' *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Não foi possível restringir o script de manutenção do brilho.' }
    $PowerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $Action = New-ScheduledTaskAction -Execute $PowerShellPath -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$BrightnessWatchdogPath`""
    $StartupTrigger = New-ScheduledTaskTrigger -AtStartup
    $Principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Stop-ScheduledTask -TaskName $BrightnessWatchdogTaskName -ErrorAction SilentlyContinue
    Register-ScheduledTask -TaskName $BrightnessWatchdogTaskName -Action $Action -Trigger $StartupTrigger -Principal $Principal -Force | Out-Null
    Start-ScheduledTask -TaskName $BrightnessWatchdogTaskName
}

function Set-DdcBrightnessLogonTasks {
    New-Item -Path $WallpaperDirectory -ItemType Directory -Force | Out-Null
    $DdcSourceBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($script:DdcBrightnessInteropSource))
    $DdcWatchdog = @"
`$DdcSource = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$DdcSourceBase64'))
try { Add-Type -TypeDefinition `$DdcSource -ErrorAction Stop } catch { exit 1 }
while (`$true) {
    try { [void][VeyonClassroomDdcBrightness]::SetAllToMaximum() } catch { }
    Start-Sleep -Seconds 15
}
"@
    Set-Content -LiteralPath $DdcBrightnessWatchdogPath -Value $DdcWatchdog -Encoding UTF8
    & icacls.exe $DdcBrightnessWatchdogPath /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' '*S-1-5-11:R' *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Não foi possível restringir o script DDC/CI de manutenção do brilho.' }

    $PowerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $Action = New-ScheduledTaskAction -Execute $PowerShellPath -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$DdcBrightnessWatchdogPath`""
    $ProfileList = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $Registered = 0
    foreach ($ProfileKey in (Get-ChildItem -LiteralPath $ProfileList -ErrorAction SilentlyContinue | Where-Object PSChildName -match '^S-1-5-21-')) {
        $Sid = $ProfileKey.PSChildName
        $ProfilePath = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty -LiteralPath $ProfileKey.PSPath -Name ProfileImagePath -ErrorAction SilentlyContinue).ProfileImagePath)
        if (-not $ProfilePath -or -not (Test-Path -LiteralPath (Join-Path $ProfilePath 'NTUSER.DAT') -PathType Leaf)) { continue }
        $LocalUser = Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { $_.SID.Value -eq $Sid } | Select-Object -First 1
        if (-not $LocalUser) { continue }

        $TaskName = $DdcBrightnessTaskPrefix + $Sid.Replace('-', '_')
        try {
            $Trigger = New-ScheduledTaskTrigger -AtLogOn -User $Sid
            $Principal = New-ScheduledTaskPrincipal -UserId $Sid -LogonType Interactive -RunLevel Limited
            Register-ScheduledTask -TaskName $TaskName -Action $Action -Trigger $Trigger -Principal $Principal -Force | Out-Null
            $Registered++
            if ($Sid -eq [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {
                Start-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
            }
        }
        catch { Write-ProfileLog "Não foi possível registrar a manutenção DDC/CI para $($LocalUser.Name): $($_.Exception.Message)" 'ERROR' }
    }
    Write-ProfileLog "Tarefas interativas de brilho DDC/CI registradas para $Registered perfil(is) local(is)."
}

function Release-ScreenBrightnessPolicy {
    Stop-ScheduledTask -TaskName $BrightnessWatchdogTaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $BrightnessWatchdogTaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $BrightnessWatchdogPath -Force -ErrorAction SilentlyContinue
    Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object TaskName -like "$DdcBrightnessTaskPrefix*" | ForEach-Object {
        Stop-ScheduledTask -TaskName $_.TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $_.TaskName -Confirm:$false -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $DdcBrightnessWatchdogPath -Force -ErrorAction SilentlyContinue
}

function Release-ClassroomWifiFilter {
    Stop-ScheduledTask -TaskName $WifiWatchdogTaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $WifiWatchdogTaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $WifiWatchdogPath -Force -ErrorAction SilentlyContinue
    & netsh.exe wlan delete filter permission=denyall networktype=infrastructure | Out-Null
    & netsh.exe wlan delete filter permission=denyall networktype=adhoc | Out-Null
    & netsh.exe wlan delete filter permission=allow "ssid=$Ssid" networktype=infrastructure | Out-Null
    & netsh.exe wlan set blockednetworks display=show | Out-Null
    Write-ProfileLog 'Filtros Wi-Fi da sala removidos. Redes disponíveis conforme os filtros restantes do Windows.'
}

function Show-ClassroomStatus {
    Write-Host "SSID configurado: $Ssid"
    Write-Host "`nPerfis Wi-Fi salvos"
    & netsh.exe wlan show profiles
    Write-Host "`nFiltros Wi-Fi"
    & netsh.exe wlan show filters
    Write-Host "`nConexão atual"
    & netsh.exe wlan show interfaces
    Write-Host "`nTarefas de manutenção"
    $Tasks = @(Get-ScheduledTask -TaskName $WifiWatchdogTaskName, $BrightnessWatchdogTaskName -ErrorAction SilentlyContinue)
    $Tasks += @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object TaskName -like "$DdcBrightnessTaskPrefix*")
    $Tasks | Select-Object TaskName, State | Format-Table -AutoSize
    Write-Host "`nPolítica de senha"
    & net.exe accounts
    try { Get-LocalUser | Where-Object Enabled | Select-Object Name, PasswordExpires, PasswordNeverExpires | Format-Table -AutoSize }
    catch { Write-ProfileLog "Não foi possível consultar as contas locais: $($_.Exception.Message)" 'ERROR' }
}

$script:DdcBrightnessInteropSource = @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;

public static class VeyonClassroomDdcBrightness
{
    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    private struct PHYSICAL_MONITOR
    {
        public IntPtr hPhysicalMonitor;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szPhysicalMonitorDescription;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, ref RECT rect, IntPtr data);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc callback, IntPtr data);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint count);

    [DllImport("dxva2.dll", SetLastError = true, CharSet = CharSet.Auto)]
    private static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint count, [Out] PHYSICAL_MONITOR[] monitors);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool GetMonitorBrightness(IntPtr monitor, out uint minimum, out uint current, out uint maximum);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool SetMonitorBrightness(IntPtr monitor, uint brightness);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool DestroyPhysicalMonitors(uint count, [In] PHYSICAL_MONITOR[] monitors);

    private static List<IntPtr> GetDisplayMonitors()
    {
        var handles = new List<IntPtr>();
        MonitorEnumProc callback = delegate(IntPtr monitor, IntPtr hdc, ref RECT rect, IntPtr data)
        {
            handles.Add(monitor);
            return true;
        };
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, callback, IntPtr.Zero);
        GC.KeepAlive(callback);
        return handles;
    }

    private static List<PHYSICAL_MONITOR> GetPhysicalMonitors()
    {
        var result = new List<PHYSICAL_MONITOR>();
        foreach (var display in GetDisplayMonitors())
        {
            uint count;
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(display, out count) || count == 0 || count > 16) continue;
            var monitors = new PHYSICAL_MONITOR[(int)count];
            if (GetPhysicalMonitorsFromHMONITOR(display, count, monitors)) result.AddRange(monitors);
        }
        return result;
    }

    public static string[] ReadBrightness()
    {
        var levels = new List<string>();
        var monitors = GetPhysicalMonitors();
        try
        {
            for (int i = 0; i < monitors.Count; ++i)
            {
                uint minimum, current, maximum;
                if (GetMonitorBrightness(monitors[i].hPhysicalMonitor, out minimum, out current, out maximum))
                    levels.Add(i.ToString(CultureInfo.InvariantCulture) + "=" + current.ToString(CultureInfo.InvariantCulture));
            }
        }
        finally { if (monitors.Count > 0) DestroyPhysicalMonitors((uint)monitors.Count, monitors.ToArray()); }
        return levels.ToArray();
    }

    public static int SetAllToMaximum()
    {
        int applied = 0;
        var monitors = GetPhysicalMonitors();
        try
        {
            foreach (var monitor in monitors)
            {
                uint minimum, current, maximum;
                if (GetMonitorBrightness(monitor.hPhysicalMonitor, out minimum, out current, out maximum) &&
                    (current >= maximum || SetMonitorBrightness(monitor.hPhysicalMonitor, maximum))) ++applied;
            }
        }
        finally { if (monitors.Count > 0) DestroyPhysicalMonitors((uint)monitors.Count, monitors.ToArray()); }
        return applied;
    }

    public static int RestoreBrightness(string[] savedLevels)
    {
        var targets = new Dictionary<int, uint>();
        foreach (var item in savedLevels ?? new string[0])
        {
            var parts = item.Split('=');
            int index; uint level;
            if (parts.Length == 2 && Int32.TryParse(parts[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out index) &&
                UInt32.TryParse(parts[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out level)) targets[index] = level;
        }
        int restored = 0;
        var monitors = GetPhysicalMonitors();
        try
        {
            foreach (var target in targets)
            {
                if (target.Key < 0 || target.Key >= monitors.Count) continue;
                uint minimum, current, maximum;
                var monitor = monitors[target.Key].hPhysicalMonitor;
                if (GetMonitorBrightness(monitor, out minimum, out current, out maximum) &&
                    target.Value >= minimum && target.Value <= maximum && SetMonitorBrightness(monitor, target.Value)) ++restored;
            }
        }
        finally { if (monitors.Count > 0) DestroyPhysicalMonitors((uint)monitors.Count, monitors.ToArray()); }
        return restored;
    }
}
'@

function Initialize-DdcBrightnessInterop {
    if (-not ('VeyonClassroomDdcBrightness' -as [type])) {
        Add-Type -TypeDefinition $script:DdcBrightnessInteropSource -ErrorAction Stop
    }
}

function Set-ScreenBrightnessMaximum {
    $WmiApplied = 0
    $DdcApplied = 0
    Save-ScreenBrightness
    $BrightnessMethods = @(Get-WmiObject -Namespace root\wmi -Class WmiMonitorBrightnessMethods -ErrorAction SilentlyContinue)
    foreach ($Monitor in $BrightnessMethods) {
        try {
            $Result = $Monitor.WmiSetBrightness(0, 100)
            if ([int]$Result -ne 0) { Write-ProfileLog "WmiSetBrightness retornou $Result para $($Monitor.InstanceName)." 'ERROR' }
            else { $WmiApplied++ }
        }
        catch { Write-ProfileLog "Falha ao ajustar brilho WMI em $($Monitor.InstanceName): $($_.Exception.Message)" 'ERROR' }
    }
    try {
        Initialize-DdcBrightnessInterop
        $DdcApplied = [VeyonClassroomDdcBrightness]::SetAllToMaximum()
    }
    catch { Write-ProfileLog "Não foi possível ajustar o brilho DDC/CI: $($_.Exception.Message)" 'ERROR' }
    if ($WmiApplied + $DdcApplied -eq 0) {
        Write-ProfileLog 'Este equipamento não expõe controle de brilho WMI ou DDC/CI compatível; nenhum ajuste foi feito.' 'ERROR'
    }
    else {
        Write-ProfileLog "Brilho ajustado ao máximo em $WmiApplied monitor(es) WMI e $DdcApplied monitor(es) DDC/CI."
    }
}

function Save-ScreenBrightness {
    if (Test-Path -LiteralPath $BrightnessBackupPath) { return }
    $OriginalBrightness = @()
    $DdcBrightness = @()
    try {
        $OriginalBrightness = @(Get-WmiObject -Namespace root\wmi -Class WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{ InstanceName = $_.InstanceName; Brightness = [int]$_.CurrentBrightness }
        })
    }
    catch { Write-ProfileLog "Não foi possível salvar o brilho WMI original: $($_.Exception.Message)" 'ERROR' }
    try {
        Initialize-DdcBrightnessInterop
    }
    catch { Write-ProfileLog "Não foi possível inicializar o backup DDC/CI: $($_.Exception.Message)" 'ERROR' }
    if ('VeyonClassroomDdcBrightness' -as [type]) {
        try { $DdcBrightness = @([VeyonClassroomDdcBrightness]::ReadBrightness()) }
        catch { Write-ProfileLog "Não foi possível salvar o brilho DDC/CI original: $($_.Exception.Message)" 'ERROR' }
    }
    ConvertTo-Json -InputObject ([pscustomobject]@{ Wmi = @($OriginalBrightness); Ddc = $DdcBrightness }) -Depth 5 | Set-Content -LiteralPath $BrightnessBackupPath -Encoding UTF8
}

function Restore-ScreenBrightness {
    if (-not (Test-Path -LiteralPath $BrightnessBackupPath)) { return }
    try {
        $SavedBrightness = Get-Content -LiteralPath $BrightnessBackupPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($SavedBrightness -is [array]) {
            $OriginalBrightness = @($SavedBrightness)
            $OriginalDdcBrightness = @()
        }
        else {
            $OriginalBrightness = @($SavedBrightness.Wmi)
            $OriginalDdcBrightness = @($SavedBrightness.Ddc)
        }
    }
    catch { Write-ProfileLog "Falha ao ler o backup de brilho: $($_.Exception.Message)" 'ERROR'; return }

    $BrightnessMethods = @(Get-WmiObject -Namespace root\wmi -Class WmiMonitorBrightnessMethods -ErrorAction SilentlyContinue)
    foreach ($SavedMonitor in $OriginalBrightness) {
        $Monitor = $BrightnessMethods | Where-Object InstanceName -eq $SavedMonitor.InstanceName | Select-Object -First 1
        if ($Monitor) {
            try {
                $Result = $Monitor.WmiSetBrightness(0, [byte]$SavedMonitor.Brightness)
                if ([int]$Result -ne 0) { throw "Falha ao restaurar o brilho de $($SavedMonitor.InstanceName)." }
            }
            catch { Write-ProfileLog "Falha ao restaurar brilho WMI em $($SavedMonitor.InstanceName): $($_.Exception.Message)" 'ERROR' }
        }
    }
    $DdcRestored = 0
    try {
        Initialize-DdcBrightnessInterop
        $DdcRestored = [VeyonClassroomDdcBrightness]::RestoreBrightness([string[]]$OriginalDdcBrightness)
    }
    catch { Write-ProfileLog "Falha ao restaurar brilho DDC/CI: $($_.Exception.Message)" 'ERROR' }
    Write-ProfileLog "Brilho original restaurado nos monitores controláveis por WMI e DDC/CI ($DdcRestored monitor(es) DDC/CI)."
}

function Refresh-DefaultMousePointers {
    param([Parameter(Mandatory)][string]$HiveRoot)

    try {
        $DefaultKey = [Microsoft.Win32.Registry]::Users.OpenSubKey('.DEFAULT\Control Panel\Cursors', $false)
        if (-not $DefaultKey) { throw 'O esquema padrão do Windows não está disponível.' }
        try {
            $DefaultCursorValues = @{}
            foreach ($ValueName in $DefaultKey.GetValueNames()) {
                $Kind = $DefaultKey.GetValueKind($ValueName).ToString()
                if ($Kind -notin @('String', 'ExpandString', 'DWord')) { continue }
                $Value = $DefaultKey.GetValue($ValueName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                $DefaultCursorValues[$ValueName] = [pscustomobject]@{ Value = $Value; Type = $Kind }
            }
        }
        finally { $DefaultKey.Close() }

        foreach ($ValueName in $DefaultCursorValues.Keys) {
            $SavedCursor = $DefaultCursorValues[$ValueName]
            $Type = if ($SavedCursor.Type -eq 'DWord') { 'DWord' } else { 'String' }
            Set-RegistryValue -Path "$HiveRoot\Control Panel\Cursors" -Name $ValueName -Value $SavedCursor.Value -Type $Type
        }
        if (-not ('VeyonClassroomNativeMethods' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class VeyonClassroomNativeMethods {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint action, uint parameter, IntPtr value, uint flags);
}
'@
        }
        [void][VeyonClassroomNativeMethods]::SystemParametersInfo(0x0057, 0, [IntPtr]::Zero, 0x0003)
    }
    catch { Write-ProfileLog "Não foi possível aplicar o esquema padrão do ponteiro: $($_.Exception.Message)" 'ERROR' }
}

function Restore-RegistryEntry {
    param([pscustomobject]$Entry, [string]$HivePrefix = '')

    $Hive = if ($Entry.RootName -eq 'HKLM') { [Microsoft.Win32.RegistryHive]::LocalMachine } else { [Microsoft.Win32.RegistryHive]::Users }
    $ViewName = if ($Entry.RegistryView) { [string]$Entry.RegistryView } else { $script:PrimaryRegistryView }
    $View = [Enum]::Parse([Microsoft.Win32.RegistryView], $ViewName)
    $BaseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, $View)
    $TargetPath = if ($Entry.RootName -eq 'HKLM') { $Entry.SubKey } else { "$HivePrefix\$($Entry.SubKey)" }
    try {
        $RegistryKey = $BaseKey.CreateSubKey($TargetPath)
        if (-not $RegistryKey) { throw "Não foi possível abrir a chave $TargetPath" }
        try {
        if (-not $Entry.Exists) {
            $RegistryKey.DeleteValue($Entry.Name, $false)
            return
        }

        $Kind = [Enum]::Parse([Microsoft.Win32.RegistryValueKind], $Entry.ValueType)
        $Value = $Entry.Value
        switch ($Entry.ValueType) {
            'Binary' { $Value = [Convert]::FromBase64String([string]$Entry.Value) }
            'None' { $Value = [Convert]::FromBase64String([string]$Entry.Value) }
            'MultiString' { $Value = [string[]]@($Entry.Value) }
            'DWord' { $Value = [int]$Entry.Value }
            'QWord' { $Value = [long]$Entry.Value }
        }
        $RegistryKey.SetValue($Entry.Name, $Value, $Kind)
        }
        finally { $RegistryKey.Close() }
    }
    finally { $BaseKey.Close() }
}

function Restore-ProfileSettings {
    if (-not (Test-Path -LiteralPath $BackupPath)) {
        Write-ProfileLog 'Não há backup de políticas para restaurar.' 'ERROR'
        return
    }

    foreach ($Entry in $script:OriginalValues | Where-Object RootName -eq 'HKLM') {
        try { Restore-RegistryEntry -Entry $Entry } catch { Write-ProfileLog "Falha ao restaurar HKLM\$($Entry.SubKey)\$($Entry.Name): $($_.Exception.Message)" 'ERROR' }
    }

    $UserEntries = $script:OriginalValues | Where-Object RootName -eq 'HKU' | Group-Object IdentityKind, Identity
    $ProfileList = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    foreach ($Group in $UserEntries) {
        $Entries = @($Group.Group)
        $FirstEntry = $Entries[0]
        $ProfilePath = $null
        $HivePrefix = $null
        if ($FirstEntry.IdentityKind -eq 'Sid') {
            $HivePrefix = $FirstEntry.Identity
            $ProfileKey = Get-ItemProperty -LiteralPath "$ProfileList\$($FirstEntry.Identity)" -Name ProfileImagePath -ErrorAction SilentlyContinue
            if ($ProfileKey) { $ProfilePath = [Environment]::ExpandEnvironmentVariables($ProfileKey.ProfileImagePath) }
            if (-not (Test-Path -LiteralPath "Registry::HKEY_USERS\$HivePrefix")) { $HivePrefix = $null }
        }
        elseif ($FirstEntry.IdentityKind -eq 'Default') {
            $ProfilePath = Join-Path $env:SystemDrive 'Users\Default'
        }
        else {
            $ProfilePath = [string]$FirstEntry.Identity
        }

        if (-not $HivePrefix -and $ProfilePath) {
            $ProfileKey = Get-ChildItem -LiteralPath $ProfileList -ErrorAction SilentlyContinue | Where-Object {
                $SavedPath = (Get-ItemProperty -LiteralPath $_.PSPath -Name ProfileImagePath -ErrorAction SilentlyContinue).ProfileImagePath
                $SavedPath -and [Environment]::ExpandEnvironmentVariables($SavedPath) -eq $ProfilePath
            } | Select-Object -First 1
            if ($ProfileKey -and (Test-Path -LiteralPath "Registry::HKEY_USERS\$($ProfileKey.PSChildName)")) {
                $HivePrefix = $ProfileKey.PSChildName
            }
        }

        $MountedHere = $false
        if (-not $HivePrefix -and $ProfilePath) {
            $HiveFile = Join-Path $ProfilePath 'NTUSER.DAT'
            if (Test-Path -LiteralPath $HiveFile -PathType Leaf) {
                $HivePrefix = 'VeyonClassroom_Restore_' + [Guid]::NewGuid().ToString('N')
                & reg.exe load "HKU\$HivePrefix" "$HiveFile" *> $null
                $MountedHere = $LASTEXITCODE -eq 0
                if (-not $MountedHere) { $HivePrefix = $null }
            }
        }

        if (-not $HivePrefix) {
            Write-ProfileLog "Perfil indisponível para restauração: $($FirstEntry.Identity)" 'ERROR'
            continue
        }

        foreach ($Entry in $Entries) {
            try { Restore-RegistryEntry -Entry $Entry -HivePrefix $HivePrefix } catch { Write-ProfileLog "Falha ao restaurar preferências em ${ProfilePath}: $($_.Exception.Message)" 'ERROR' }
        }
        if ($MountedHere) {
            [GC]::Collect()
            [GC]::WaitForPendingFinalizers()
            & reg.exe unload "HKU\$HivePrefix" *> $null
        }
    }

    if (Test-Path -LiteralPath $AppLockerBackupPath) {
        try { Set-AppLockerPolicy -XmlPolicy $AppLockerBackupPath -ErrorAction Stop; Write-ProfileLog 'Política AppLocker local anterior restaurada.' }
        catch { Write-ProfileLog "Falha ao restaurar AppLocker: $($_.Exception.Message)" 'ERROR' }
    }

    if (Test-Path -LiteralPath $ServiceBackupPath) {
        $SavedServices = Get-Content -LiteralPath $ServiceBackupPath -Raw | ConvertFrom-Json
        foreach ($Name in @('AppIDSvc', 'bthserv', 'WlanSvc')) {
            $Saved = $SavedServices.$Name
            if (-not $Saved) { continue }
            try {
                Set-Service -Name $Name -StartupType $Saved.StartType -ErrorAction Stop
                if ($Saved.WasRunning) { Start-Service -Name $Name -ErrorAction SilentlyContinue }
                else { Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue }
            }
            catch { Write-ProfileLog "Falha ao restaurar o serviço ${Name}: $($_.Exception.Message)" 'ERROR' }
        }
    }

    Restore-PasswordPolicy
    Release-ClassroomWifiFilter
    Release-ScreenBrightnessPolicy
    Restore-ScreenBrightness

    if (Test-Path -LiteralPath $DeviceBackupPath) {
        try {
            $EnabledDevices = @(Get-Content -LiteralPath $DeviceBackupPath -Raw -Encoding UTF8 | ConvertFrom-Json)
            foreach ($InstanceId in $EnabledDevices) {
                try { Enable-PnpDevice -InstanceId ([string]$InstanceId) -Confirm:$false -ErrorAction Stop }
                catch { Write-ProfileLog "Não foi possível reativar o dispositivo Bluetooth ${InstanceId}: $($_.Exception.Message)" 'ERROR' }
            }
        }
        catch { Write-ProfileLog "Falha ao restaurar os dispositivos Bluetooth: $($_.Exception.Message)" 'ERROR' }
    }

    if (Test-Path -LiteralPath $WallpaperBackupMetadataPath) {
        try {
            $WallpaperEntries = @(Get-Content -LiteralPath $WallpaperBackupMetadataPath -Raw -Encoding UTF8 | ConvertFrom-Json)
            foreach ($WallpaperEntry in $WallpaperEntries) {
                if ($WallpaperEntry.OriginalExists) {
                    if (-not $WallpaperEntry.OriginalCopy -or -not (Test-Path -LiteralPath $WallpaperEntry.OriginalCopy -PathType Leaf)) {
                        throw "Cópia original ausente para $($WallpaperEntry.Destination)"
                    }
                    $DestinationDirectory = Split-Path -Parent $WallpaperEntry.Destination
                    New-Item -Path $DestinationDirectory -ItemType Directory -Force | Out-Null
                    Copy-Item -LiteralPath $WallpaperEntry.OriginalCopy -Destination $WallpaperEntry.Destination -Force
                    if ($WallpaperEntry.OriginalSddl) {
                        $OriginalAcl = [System.Security.AccessControl.FileSecurity]::new()
                        $OriginalAcl.SetSecurityDescriptorSddlForm([string]$WallpaperEntry.OriginalSddl)
                        Set-Acl -LiteralPath $WallpaperEntry.Destination -AclObject $OriginalAcl
                    }
                }
                else {
                    Remove-Item -LiteralPath $WallpaperEntry.Destination -Force -ErrorAction SilentlyContinue
                }
            }
        }
        catch { Write-ProfileLog "Falha ao restaurar o arquivo de plano de fundo: $($_.Exception.Message)" 'ERROR' }
    }

    if ($Failures.Count -gt 0) {
        Write-ProfileLog 'A restauração teve falhas. Os arquivos de backup foram mantidos para uma nova tentativa.' 'ERROR'
        return
    }

    Remove-Item -LiteralPath $BackupPath, $ServiceBackupPath, $DeviceBackupPath, $PasswordBackupPath, $BrightnessBackupPath, $AppLockerBackupPath, $WallpaperBackupMetadataPath -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $LogDirectory -PathType Container) {
        Get-ChildItem -LiteralPath $LogDirectory -Filter 'papel-de-parede_original_*.bak' -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    Write-ProfileLog 'Restauração das políticas da sala concluída. Navegadores removidos precisam ser reinstalados separadamente.'
}

function Get-ProfileDirectories {
    $Paths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $ProfileList = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'

    Get-ChildItem -LiteralPath $ProfileList -ErrorAction SilentlyContinue | ForEach-Object {
        $ProfilePath = (Get-ItemProperty -LiteralPath $_.PSPath -Name ProfileImagePath -ErrorAction SilentlyContinue).ProfileImagePath
        if ($ProfilePath) {
            $ExpandedPath = [Environment]::ExpandEnvironmentVariables($ProfilePath)
            if (Test-Path -LiteralPath $ExpandedPath -PathType Container) {
                [void]$Paths.Add($ExpandedPath)
            }
        }
    }

    $DefaultPath = Join-Path $env:SystemDrive 'Users\Default'
    if (Test-Path -LiteralPath $DefaultPath -PathType Container) {
        [void]$Paths.Add($DefaultPath)
    }

    return $Paths
}

function Set-UserProfilePolicy {
    param([string]$HiveRoot, [string]$IdentityKind, [string]$IdentityValue)

    $script:CurrentProfileIdentity = [pscustomobject]@{ Kind = $IdentityKind; Value = $IdentityValue }

    $ExplorerPolicy = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer"
    Set-RegistryValue -Path $ExplorerPolicy -Name NoPersonalization -Value 1
    Set-RegistryValue -Path $ExplorerPolicy -Name NoThemesTab -Value 1
    Set-RegistryValue -Path $ExplorerPolicy -Name NoPinningToTaskbar -Value 1
    Set-RegistryValue -Path $ExplorerPolicy -Name NoChangeStartMenu -Value 1
    Set-RegistryValue -Path $ExplorerPolicy -Name NoSetTaskbar -Value 1
    Set-RegistryValue -Path $ExplorerPolicy -Name LockTaskbar -Value 1
    Set-RegistryValue -Path $ExplorerPolicy -Name SettingsPageVisibility -Value 'hide:personalization;lockscreen;taskbar;display' -Type String
    Set-RegistryValue -Path "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\ActiveDesktop" -Name NoChangingWallPaper -Value 1
    Set-RegistryValue -Path "$HiveRoot\Software\Policies\Microsoft\Windows\Explorer" -Name DisableControlCenter -Value 1

    $NetworkConnectionsPolicy = "$HiveRoot\Software\Policies\Microsoft\Windows\Network Connections"
    Set-RegistryValue -Path $NetworkConnectionsPolicy -Name NC_LanConnect -Value 0
    Set-RegistryValue -Path $NetworkConnectionsPolicy -Name NC_LanProperties -Value 1

    $SystemPolicy = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\System"
    Set-RegistryValue -Path $SystemPolicy -Name NoDispAppearancePage -Value 1
    Set-RegistryValue -Path $SystemPolicy -Name NoDispCPL -Value 1
    Set-RegistryValue -Path $SystemPolicy -Name NoDispBackgroundPage -Value 1
    Set-RegistryValue -Path $SystemPolicy -Name NoDispScrSavPage -Value 1
    Set-RegistryValue -Path $SystemPolicy -Name NoColorChoice -Value 1
    Set-RegistryValue -Path $SystemPolicy -Name NoVisualStyleChoice -Value 1
    $PersonalizationPolicy = "$HiveRoot\Software\Policies\Microsoft\Windows\Personalization"
    Set-RegistryValue -Path $PersonalizationPolicy -Name NoChangingSoundScheme -Value 1
    Set-RegistryValue -Path $PersonalizationPolicy -Name NoChangingMousePointers -Value 1
    $DefaultTheme = Join-Path $env:SystemRoot 'Resources\Themes\aero.theme'
    if (Test-Path -LiteralPath $DefaultTheme -PathType Leaf) {
        Set-RegistryValue -Path $PersonalizationPolicy -Name ThemeFile -Value $DefaultTheme -Type String
    }
    Refresh-DefaultMousePointers -HiveRoot $HiveRoot

    $ExplorerAdvanced = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    Set-RegistryValue -Path $ExplorerAdvanced -Name TaskbarDa -Value 0
    Set-RegistryValue -Path $ExplorerAdvanced -Name TaskbarMn -Value 0

    $FeedsPolicy = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\Windows Feeds"
    Set-RegistryValue -Path $FeedsPolicy -Name EnableFeeds -Value 0
    Set-RegistryValue -Path "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Feeds" -Name ShellFeedsTaskbarViewMode -Value 2
    Set-RegistryValue -Path "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Feeds" -Name ShellFeedsTaskbarOpenOnHover -Value 0

    if ($script:WallpaperReady) {
        $WallpaperPolicy = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Policies\System"
        Set-RegistryValue -Path $WallpaperPolicy -Name Wallpaper -Value $script:WallpaperPath -Type String
        Set-RegistryValue -Path $WallpaperPolicy -Name WallpaperStyle -Value '10' -Type String
    }
    $script:CurrentProfileIdentity = $null
}

function Apply-PoliciesToAllProfiles {
    $ProfileList = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $LoadedSids = @{}
    Get-ChildItem -LiteralPath 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue | Where-Object {
        $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notlike '*_Classes'
    } | ForEach-Object {
        $LoadedSids[$_.PSChildName] = $_.Name
    }

    foreach ($ProfileKey in (Get-ChildItem -LiteralPath $ProfileList -ErrorAction SilentlyContinue)) {
        $ProfilePath = (Get-ItemProperty -LiteralPath $ProfileKey.PSPath -Name ProfileImagePath -ErrorAction SilentlyContinue).ProfileImagePath
        if (-not $ProfilePath) { continue }
        $ProfilePath = [Environment]::ExpandEnvironmentVariables($ProfilePath)
        if (-not (Test-Path -LiteralPath (Join-Path $ProfilePath 'NTUSER.DAT') -PathType Leaf)) { continue }

        if ($LoadedSids.ContainsKey($ProfileKey.PSChildName)) {
            try {
                Set-UserProfilePolicy -HiveRoot "Registry::HKEY_USERS\$($ProfileKey.PSChildName)" -IdentityKind Sid -IdentityValue $ProfileKey.PSChildName
                Write-ProfileLog "Políticas de usuário aplicadas ao perfil carregado $ProfilePath"
            }
            catch { Write-ProfileLog "Falha ao configurar o perfil ${ProfilePath}, linha $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)" 'ERROR' }
            continue
        }

        $MountName = 'VeyonClassroom_' + [Guid]::NewGuid().ToString('N')
        $HiveFile = Join-Path $ProfilePath 'NTUSER.DAT'
        & reg.exe load "HKU\$MountName" "$HiveFile" *> $null
        if ($LASTEXITCODE -ne 0) {
            Write-ProfileLog "Não foi possível carregar o perfil offline $ProfilePath" 'ERROR'
            continue
        }

        try {
            Set-UserProfilePolicy -HiveRoot "Registry::HKEY_USERS\$MountName" -IdentityKind Profile -IdentityValue $ProfilePath
            Write-ProfileLog "Políticas de usuário aplicadas ao perfil offline $ProfilePath"
        }
        catch { Write-ProfileLog "Falha ao configurar o perfil ${ProfilePath}, linha $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)" 'ERROR' }
        finally {
            [GC]::Collect()
            [GC]::WaitForPendingFinalizers()
            & reg.exe unload "HKU\$MountName" *> $null
        }
    }

    $DefaultHive = Join-Path $env:SystemDrive 'Users\Default\NTUSER.DAT'
    if (Test-Path -LiteralPath $DefaultHive -PathType Leaf) {
        $MountName = 'VeyonClassroom_Default_' + [Guid]::NewGuid().ToString('N')
        & reg.exe load "HKU\$MountName" "$DefaultHive" *> $null
        if ($LASTEXITCODE -eq 0) {
            try {
                Set-UserProfilePolicy -HiveRoot "Registry::HKEY_USERS\$MountName" -IdentityKind Default -IdentityValue 'Default'
            }
            catch { Write-ProfileLog "Falha ao configurar o perfil padrão: $($_.Exception.Message)" 'ERROR' }
            finally {
                [GC]::Collect()
                [GC]::WaitForPendingFinalizers()
                & reg.exe unload "HKU\$MountName" *> $null
            }
        }
    }
}

function Get-BrowserProfileRoots {
    $Roots = [System.Collections.Generic.List[string]]::new()
    foreach ($ProfilePath in (Get-ProfileDirectories)) {
        $Roots.Add((Join-Path $ProfilePath 'AppData\Local\Google\Chrome\User Data'))
        $Roots.Add((Join-Path $ProfilePath 'AppData\Local\Microsoft\Edge\User Data'))
    }
    return $Roots
}

function Set-BrowserPolicies {
    $ExtensionPolicies = @{
        '*' = @{ installation_mode = 'blocked' }
    }

    foreach ($Root in (Get-BrowserProfileRoots)) {
        if (-not (Test-Path -LiteralPath $Root -PathType Container)) { continue }
        Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -eq 'Default' -or $_.Name -match '^Profile '
        } | ForEach-Object {
            $ExtensionDirectory = Join-Path $_.FullName 'Extensions'
            if (Test-Path -LiteralPath $ExtensionDirectory -PathType Container) {
                Get-ChildItem -LiteralPath $ExtensionDirectory -Directory -ErrorAction SilentlyContinue | Where-Object {
                    $_.Name -match '^[a-p]{32}$'
                } | ForEach-Object {
                    $ExtensionPolicies[$_.Name] = @{ installation_mode = 'removed' }
                }
            }
        }
    }

    $ExtensionSettings = $ExtensionPolicies | ConvertTo-Json -Depth 5 -Compress
    $Chrome = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Google\Chrome'
    $Edge = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Edge'

    foreach ($BrowserPolicy in @($Chrome, $Edge)) {
        Set-RegistryValue -Path $BrowserPolicy -Name ExtensionSettings -Value $ExtensionSettings -Type String
        Set-RegistryValue -Path $BrowserPolicy -Name BrowserSignin -Value 0
        Set-RegistryValue -Path $BrowserPolicy -Name SyncDisabled -Value 1
        Set-RegistryValue -Path $BrowserPolicy -Name BrowserAddPersonEnabled -Value 0
        Set-RegistryValue -Path $BrowserPolicy -Name BrowserGuestModeEnabled -Value 0
        Set-RegistryValue -Path $BrowserPolicy -Name ShowHomeButton -Value 1
        Set-RegistryValue -Path $BrowserPolicy -Name BookmarkBarEnabled -Value 0
        Set-RegistryValue -Path $BrowserPolicy -Name HomepageIsNewTabPage -Value 0
        Set-RegistryValue -Path $BrowserPolicy -Name HomepageLocation -Value 'https://www.sp.senai.br/' -Type String
        Set-RegistryValue -Path $BrowserPolicy -Name RestoreOnStartup -Value 4
        Set-RegistryValue -Path "$BrowserPolicy\RestoreOnStartupURLs" -Name '1' -Value 'https://www.sp.senai.br/' -Type String
        Set-RegistryValue -Path $BrowserPolicy -Name RestoreOnStartupUserURLsEnabled -Value 0
    }

    Set-RegistryValue -Path $Chrome -Name EditBookmarksEnabled -Value 0
    Set-RegistryValue -Path $Chrome -Name NTPCustomBackgroundEnabled -Value 0
    Set-RegistryValue -Path $Chrome -Name NTPContentSuggestionsEnabled -Value 0
    Set-RegistryValue -Path $Chrome -Name WebAppInstallByUserEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name EditFavoritesEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name NewTabPageAllowedBackgroundTypes -Value 3
    Set-RegistryValue -Path $Edge -Name NewTabPageContentEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name NewTabPageQuickLinksEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name NewTabPageAppLauncherEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name WebAppInstallByUserEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name HubsSidebarEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name EdgeSidebarCustomizeEnabled -Value 0

    Set-RegistryValue -Path $Edge -Name BrowserAddProfileEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name NonRemovableProfileEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name StartupBoostEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name BackgroundModeEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name GuidedSwitchEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name ImplicitSignInEnabled -Value 0
    Set-RegistryValue -Path $Edge -Name NonMicrosoftAccountSignInEnabled -Value 0

    Set-RegistryValue -Path $Chrome -Name BrowserThemeColor -Value '{"color":"#ffffff","isDefault":true}' -Type String
    Set-RegistryValue -Path $Chrome -Name DefaultSearchProviderEnabled -Value 1
    Set-RegistryValue -Path $Chrome -Name DefaultSearchProviderName -Value 'Google' -Type String
    Set-RegistryValue -Path $Chrome -Name DefaultSearchProviderKeyword -Value 'google.com' -Type String
    Set-RegistryValue -Path $Chrome -Name DefaultSearchProviderSearchURL -Value 'https://www.google.com/search?q={searchTerms}' -Type String
    Set-RegistryValue -Path $Chrome -Name DefaultSearchProviderSuggestURL -Value 'https://www.google.com/complete/search?output=chrome&q={searchTerms}' -Type String
    Set-RegistryValue -Path $Chrome -Name DefaultSearchProviderIconURL -Value 'https://www.google.com/favicon.ico' -Type String
    Set-RegistryValue -Path $Edge -Name DefaultSearchProviderEnabled -Value 1
    Set-RegistryValue -Path $Edge -Name DefaultSearchProviderName -Value 'Bing' -Type String
    Set-RegistryValue -Path $Edge -Name DefaultSearchProviderKeyword -Value 'bing.com' -Type String
    Set-RegistryValue -Path $Edge -Name DefaultSearchProviderSearchURL -Value 'https://www.bing.com/search?q={searchTerms}' -Type String
    Set-RegistryValue -Path $Edge -Name DefaultSearchProviderSuggestURL -Value 'https://www.bing.com/osjson.aspx?query={searchTerms}' -Type String
    Set-RegistryValue -Path $Edge -Name DefaultSearchProviderIconURL -Value 'https://www.bing.com/favicon.ico' -Type String
    Write-ProfileLog "Políticas gerenciadas do Chrome e Edge configuradas. IDs existentes de extensões encontrados: $($ExtensionPolicies.Count - 1)."
}

function Set-ComputerPolicies {
    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Personalization' -Name NoChangingLockScreen -Value 1
    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Personalization' -Name NoChangingStartMenuBackground -Value 1
    if ($script:WallpaperReady) {
        Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Personalization' -Name LockScreenImage -Value $script:WallpaperPath -Type String
    }
    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds' -Name EnableFeeds -Value 0
    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Dsh' -Name AllowNewsAndInterests -Value 0
    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Appx' -Name BlockNonAdminUserInstall -Value 1
    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Installer' -Name DisableMSI -Value 1
    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\WindowsStore' -Name RemoveWindowsStore -Value 1

    $BluetoothPolicy = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Bluetooth'
    Set-RegistryValue -Path $BluetoothPolicy -Name AllowBluetooth -Value 0
    $BluetoothService = Get-Service -Name bthserv -ErrorAction SilentlyContinue
    if ($BluetoothService) {
        Save-ServiceState -Name bthserv
        Save-OriginalRegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\bthserv' -Name Start
        Stop-Service -Name bthserv -Force -ErrorAction SilentlyContinue
        Set-Service -Name bthserv -StartupType Disabled
    }
    Disable-BluetoothDevices

    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\System' -Name DisableAcrylicBackgroundOnLogon -Value 1
    Set-RegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Explorer' -Name LockTaskbar -Value 1
    Write-ProfileLog 'Políticas de bloqueio de personalização, widgets, Bluetooth e instalação de pacotes aplicadas.'
}

function Get-ClassroomBrowserExecutables {
    param([switch]$MachineOnly)
    $Paths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $ProgramDirectories = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ }
    foreach ($Directory in $ProgramDirectories) {
        foreach ($RelativePath in @('Google\Chrome\Application\chrome.exe', 'Microsoft\Edge\Application\msedge.exe')) {
            $Path = Join-Path $Directory $RelativePath
            if (Test-Path -LiteralPath $Path -PathType Leaf) { [void]$Paths.Add($Path) }
        }
    }

    if ($MachineOnly) { return $Paths }

    foreach ($ProfilePath in (Get-ProfileDirectories)) {
        foreach ($RelativePath in @('AppData\Local\Google\Chrome\Application\chrome.exe', 'AppData\Local\Microsoft\Edge\Application\msedge.exe')) {
            $Path = Join-Path $ProfilePath $RelativePath
            if (Test-Path -LiteralPath $Path -PathType Leaf) { [void]$Paths.Add($Path) }
        }
    }

    return $Paths
}

function New-SenaiBrowserShortcuts {
    $PublicDesktop = Join-Path $env:PUBLIC 'Desktop'
    New-Item -Path $PublicDesktop -ItemType Directory -Force | Out-Null
    $ShortcutTargets = @(
        @{ Pattern = '(?i)\\Google\\Chrome\\Application\\chrome\.exe$'; Name = 'Portal SENAI - Google Chrome.lnk' },
        @{ Pattern = '(?i)\\Microsoft\\Edge\\Application\\msedge\.exe$'; Name = 'Portal SENAI - Microsoft Edge.lnk' }
    )
    $Shell = New-Object -ComObject WScript.Shell
    foreach ($Target in $ShortcutTargets) {
        $Executable = Get-ClassroomBrowserExecutables | Where-Object {
            ($_ -match $Target.Pattern) -and (($_ -like "$env:ProgramFiles*") -or ($_ -like "${env:ProgramFiles(x86)}*"))
        } | Select-Object -First 1
        if (-not $Executable) {
            Write-ProfileLog "Atalho do portal não criado porque o navegador não está instalado para todos os usuários: $($Target.Name)" 'ERROR'
            continue
        }
        $ShortcutPath = Join-Path $PublicDesktop $Target.Name
        $Shortcut = $Shell.CreateShortcut($ShortcutPath)
        $Shortcut.TargetPath = $Executable
        $Shortcut.Arguments = 'https://www.sp.senai.br/'
        $Shortcut.WorkingDirectory = Split-Path -Parent $Executable
        $Shortcut.IconLocation = "$Executable,0"
        $Shortcut.Save()
    }
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($Shell)
    Write-ProfileLog 'Atalhos públicos do portal SENAI criados para Chrome e Edge.'
}

function Set-AppLockerBaseline {
    $BrowserExecutables = @(Get-ClassroomBrowserExecutables -MachineOnly)
    $HasChrome = $BrowserExecutables | Where-Object { $_ -match '(?i)\\Google\\Chrome\\Application\\chrome\.exe$' }
    $HasEdge = $BrowserExecutables | Where-Object { $_ -match '(?i)\\Microsoft\\Edge\\Application\\msedge\.exe$' }
    if (-not $HasChrome -or -not $HasEdge) {
        Write-ProfileLog 'Chrome e Edge não foram encontrados em instalações padrão. AppLocker ficou sem impor bloqueios para manter disponíveis os navegadores da sala.' 'ERROR'
        return
    }

    $AppIdService = Get-Service -Name AppIDSvc -ErrorAction SilentlyContinue
    if (-not $AppIdService) {
        Write-ProfileLog 'AppLocker não está disponível nesta edição do Windows.' 'ERROR'
        return
    }

    Save-ServiceState -Name AppIDSvc
    Save-OriginalRegistryValue -Path 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\AppIDSvc' -Name Start
    if (-not (Test-Path -LiteralPath $AppLockerBackupPath)) {
        try {
            Get-AppLockerPolicy -Local -Xml -ErrorAction Stop | Set-Content -LiteralPath $AppLockerBackupPath -Encoding UTF8
        }
        catch {
            Write-ProfileLog "Não foi possível salvar a política AppLocker anterior: $($_.Exception.Message)" 'ERROR'
        }
    }
    try {
        if (-not (Test-Path -LiteralPath $AppLockerBackupPath)) { throw 'arquivo de backup ausente' }
        [xml]$OriginalAppLockerPolicy = Get-Content -LiteralPath $AppLockerBackupPath -Raw -ErrorAction Stop
        if ($OriginalAppLockerPolicy.DocumentElement.LocalName -ne 'AppLockerPolicy') { throw 'o XML não contém uma política AppLocker' }
    }
    catch {
        Write-ProfileLog "AppLocker não será alterado sem um backup local válido: $($_.Exception.Message)" 'ERROR'
        return
    }

    $Enforcement = if ($AuditOnly) { 'AuditOnly' } else { 'Enabled' }
    $PolicyXml = @"
<AppLockerPolicy Version="1">
  <RuleCollection Type="Exe" EnforcementMode="$Enforcement">
    <FilePathRule Id="a9e8db6a-b2bf-4dd0-8c8a-7d82f92587aa" Name="Executáveis do Windows" Description="Permite binários fornecidos pelo Windows" UserOrGroupSid="S-1-1-0" Action="Allow"><Conditions><FilePathCondition Path="%WINDIR%\*" /></Conditions></FilePathRule>
    <FilePathRule Id="5e8dc530-772d-4f79-9811-9b69cfb8c53e" Name="Programas instalados pela TI" Description="Permite aplicativos instalados em Program Files" UserOrGroupSid="S-1-1-0" Action="Allow"><Conditions><FilePathCondition Path="%PROGRAMFILES%\*" /></Conditions></FilePathRule>
    <FilePathRule Id="67b4d078-7ac2-46f2-bbdb-5e51fcd497f4" Name="Programas instalados pela TI x86" Description="Permite aplicativos de 32 bits instalados em Program Files" UserOrGroupSid="S-1-1-0" Action="Allow"><Conditions><FilePathCondition Path="%PROGRAMFILES(X86)%\*" /></Conditions></FilePathRule>
    <FilePathRule Id="b8e31ed1-139a-43c9-8e0e-a2c31e525bcc" Name="Administradores" Description="Permite manutenção administrativa" UserOrGroupSid="S-1-5-32-544" Action="Allow"><Conditions><FilePathCondition Path="*" /></Conditions></FilePathRule>
  </RuleCollection>
  <RuleCollection Type="Script" EnforcementMode="$Enforcement">
    <FilePathRule Id="f78a689c-552f-4dc6-bbbb-71a16f08a922" Name="Scripts do Windows" Description="Permite scripts do Windows" UserOrGroupSid="S-1-1-0" Action="Allow"><Conditions><FilePathCondition Path="%WINDIR%\*" /></Conditions></FilePathRule>
    <FilePathRule Id="ef842196-afb3-4abd-9bd2-66330f2e58d7" Name="Scripts instalados pela TI" Description="Permite scripts em Program Files" UserOrGroupSid="S-1-1-0" Action="Allow"><Conditions><FilePathCondition Path="%PROGRAMFILES%\*" /></Conditions></FilePathRule>
    <FilePathRule Id="2938f5f4-410c-4218-8474-10fb87d2f0a4" Name="Scripts instalados pela TI x86" Description="Permite scripts em Program Files x86" UserOrGroupSid="S-1-1-0" Action="Allow"><Conditions><FilePathCondition Path="%PROGRAMFILES(X86)%\*" /></Conditions></FilePathRule>
    <FilePathRule Id="0f335ca5-464e-4b3f-aa96-d5a0bcbf6277" Name="Scripts protegidos do perfil da sala" Description="Permite as tarefas agendadas protegidas de manutenção de rede e brilho" UserOrGroupSid="S-1-1-0" Action="Allow"><Conditions><FilePathCondition Path="%OSDRIVE%\ProgramData\VeyonClassroom\*" /></Conditions></FilePathRule>
    <FilePathRule Id="2171530c-40c6-46df-a02d-d14182bfa0e8" Name="Scripts de administradores" Description="Permite scripts administrativos" UserOrGroupSid="S-1-5-32-544" Action="Allow"><Conditions><FilePathCondition Path="*" /></Conditions></FilePathRule>
  </RuleCollection>
  <RuleCollection Type="Msi" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Appx" EnforcementMode="NotConfigured" />
</AppLockerPolicy>
"@

    $PolicyFile = Join-Path $env:TEMP 'VeyonClassroom-AppLocker.xml'
    Set-Content -LiteralPath $PolicyFile -Value $PolicyXml -Encoding UTF8
    try {
        Set-Service -Name AppIDSvc -StartupType Automatic
        Start-Service -Name AppIDSvc -ErrorAction SilentlyContinue
        Set-AppLockerPolicy -XmlPolicy $PolicyFile -ErrorAction Stop
        $Mode = if ($AuditOnly) { 'auditoria' } else { 'bloqueio' }
        Write-ProfileLog "AppLocker aplicado em modo $Mode para executáveis e scripts fora dos diretórios gerenciados."
    }
    catch {
        Write-ProfileLog "Falha ao aplicar a política AppLocker: $($_.Exception.Message)" 'ERROR'
    }
    finally {
        Remove-Item -LiteralPath $PolicyFile -Force -ErrorAction SilentlyContinue
    }
}

function Remove-OtherBrowsers {
    $Pattern = '(?i)(Firefox|Brave|Opera|Vivaldi|Chromium|Waterfox|Tor Browser|Yandex Browser|Safari|Pale Moon|Maxthon|Comodo Dragon|Avast Secure Browser|AVG Secure Browser|Epic Privacy Browser|Slimjet|SRWare Iron|Floorp|LibreWolf|Mullvad Browser|Zen Browser|DuckDuckGo Browser|Naver Whale|UC Browser|Cent Browser|Falkon|Iridium|K-Meleon|SeaMonkey|Midori|Qutebrowser|Thorium|Sidekick|CCleaner Browser|UR Browser|Arc Browser|Google Chrome.*(Beta|Canary|Dev)|Microsoft Edge.*(Beta|Canary|Dev))'
    $Entries = [System.Collections.Generic.List[object]]::new()
    $MachineRoots = @(
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )

    foreach ($Root in $MachineRoots) {
        if (-not (Test-Path -LiteralPath $Root)) { continue }
        foreach ($EntryKey in (Get-ChildItem -LiteralPath $Root -ErrorAction SilentlyContinue)) {
            $Entry = Get-ItemProperty -LiteralPath $EntryKey.PSPath -ErrorAction SilentlyContinue
            if ($Entry.DisplayName -match $Pattern -and $Entry.DisplayName -notmatch '(?i)WebView|Update|Driver') {
                $Entries.Add([pscustomobject]@{
                    DisplayName = $Entry.DisplayName
                    QuietUninstallString = $Entry.QuietUninstallString
                    UninstallString = $Entry.UninstallString
                    ProfilePath = $null
                })
            }
        }
    }

    foreach ($ProfilePath in (Get-ProfileDirectories)) {
        $ProfileHive = Join-Path $ProfilePath 'NTUSER.DAT'
        if (-not (Test-Path -LiteralPath $ProfileHive -PathType Leaf)) { continue }

        $HiveName = $null
        $ProfileSid = $null
        $ProfileKey = Get-ChildItem -LiteralPath 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -ErrorAction SilentlyContinue | Where-Object {
            [Environment]::ExpandEnvironmentVariables((Get-ItemProperty -LiteralPath $_.PSPath -Name ProfileImagePath -ErrorAction SilentlyContinue).ProfileImagePath) -eq $ProfilePath
        } | Select-Object -First 1
        if ($ProfileKey -and (Test-Path -LiteralPath "Registry::HKEY_USERS\$($ProfileKey.PSChildName)")) {
            $HiveName = $ProfileKey.PSChildName
            $ProfileSid = $HiveName
        }
        else {
            $HiveName = 'VeyonClassroom_Uninstall_' + [Guid]::NewGuid().ToString('N')
            & reg.exe load "HKU\$HiveName" "$ProfileHive" *> $null
            if ($LASTEXITCODE -ne 0) { continue }
        }

        try {
            foreach ($UserRoot in @(
                "Registry::HKEY_USERS\$HiveName\Software\Microsoft\Windows\CurrentVersion\Uninstall",
                "Registry::HKEY_USERS\$HiveName\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"
            )) {
                if (Test-Path -LiteralPath $UserRoot) {
                    foreach ($EntryKey in (Get-ChildItem -LiteralPath $UserRoot -ErrorAction SilentlyContinue)) {
                        $Entry = Get-ItemProperty -LiteralPath $EntryKey.PSPath -ErrorAction SilentlyContinue
                        if ($Entry.DisplayName -match $Pattern -and $Entry.DisplayName -notmatch '(?i)WebView|Update|Driver') {
                            $Entries.Add([pscustomobject]@{
                                DisplayName = $Entry.DisplayName
                                QuietUninstallString = $Entry.QuietUninstallString
                                UninstallString = $Entry.UninstallString
                                ProfilePath = $ProfilePath
                            })
                        }
                    }
                }
            }
        }
        finally {
            if (-not $ProfileSid) {
                [GC]::Collect()
                [GC]::WaitForPendingFinalizers()
                & reg.exe unload "HKU\$HiveName" *> $null
            }
        }
    }

    foreach ($Entry in $Entries | Sort-Object DisplayName, ProfilePath, QuietUninstallString, UninstallString -Unique) {
        $Command = if ($Entry.QuietUninstallString) { $Entry.QuietUninstallString } else { $Entry.UninstallString }
        if (-not $Command) {
            Write-ProfileLog "Navegador encontrado sem comando de remoção: $($Entry.DisplayName)" 'ERROR'
            continue
        }

        if ($Command -match '(?i)msiexec(?:\.exe)?\s+.*?({[0-9A-F-]{36}})') {
            $ProductCode = $Matches[1]
            try {
                $Process = Start-Process -FilePath "$env:SystemRoot\System32\msiexec.exe" -ArgumentList @('/x', $ProductCode, '/qn', '/norestart') -Wait -PassThru
            }
            catch {
                Write-ProfileLog "Falha ao remover $($Entry.DisplayName): $($_.Exception.Message)" 'ERROR'
                continue
            }
        }
        else {
            $Executable = $null
            $UninstallArguments = ''
            if ($Command -match '^\s*"([^"]+\.exe)"\s*(.*)$') {
                $Executable = $Matches[1]
                $UninstallArguments = $Matches[2]
            }
            elseif ($Command -match '^\s*([^\s]+\.exe)\s*(.*)$') {
                $Executable = $Matches[1]
                $UninstallArguments = $Matches[2]
            }

            if ($Executable -and $Entry.ProfilePath) {
                $UninstallArguments = $UninstallArguments.Replace('%LOCALAPPDATA%', (Join-Path $Entry.ProfilePath 'AppData\Local'))
                $UninstallArguments = $UninstallArguments.Replace('%APPDATA%', (Join-Path $Entry.ProfilePath 'AppData\Roaming'))
                $UninstallArguments = $UninstallArguments.Replace('%USERPROFILE%', $Entry.ProfilePath)
                $Executable = $Executable.Replace('%LOCALAPPDATA%', (Join-Path $Entry.ProfilePath 'AppData\Local'))
                $Executable = $Executable.Replace('%APPDATA%', (Join-Path $Entry.ProfilePath 'AppData\Roaming'))
                $Executable = $Executable.Replace('%USERPROFILE%', $Entry.ProfilePath)
            }
            $Executable = [Environment]::ExpandEnvironmentVariables($Executable)
            $UninstallArguments = [Environment]::ExpandEnvironmentVariables($UninstallArguments)

            if (-not $Executable -or -not (Test-Path -LiteralPath $Executable -PathType Leaf)) {
                Write-ProfileLog "Não foi possível localizar o desinstalador de $($Entry.DisplayName)" 'ERROR'
                continue
            }

            $Signature = Get-AuthenticodeSignature -LiteralPath $Executable
            if ($Signature.Status -ne 'Valid' -or $Signature.SignerCertificate.Subject -notmatch '(?i)Mozilla|Brave|Opera|Vivaldi|Waterfox|Yandex|Apple|Avast|AVG|Maxthon|Slimjet|Pale Moon|Moonchild|Epic|Comodo|Tor Project|LibreWolf|Mullvad|Floorp|Zen Browser|DuckDuckGo|Naver|Cent Browser|Falkon|Iridium|SeaMonkey|Midori|Qutebrowser|Thorium|Sidekick|CCleaner|UR Browser|Arc Browser|Google|Microsoft') {
                Write-ProfileLog "Desinstalador sem assinatura reconhecida, ignorado: $Executable" 'ERROR'
                continue
            }

            if (-not $UninstallArguments) { $UninstallArguments = '/S' }
            try {
                $Process = Start-Process -FilePath $Executable -ArgumentList $UninstallArguments -Wait -PassThru
            }
            catch {
                Write-ProfileLog "Falha ao remover $($Entry.DisplayName): $($_.Exception.Message)" 'ERROR'
                continue
            }
        }

        if ($Process.ExitCode -eq 0 -or $Process.ExitCode -eq 3010) {
            Write-ProfileLog "Desinstalação solicitada: $($Entry.DisplayName) (código $($Process.ExitCode))."
        }
        else {
            Write-ProfileLog "Desinstalação pendente para $($Entry.DisplayName) (código $($Process.ExitCode))." 'ERROR'
        }
    }

    if ($Entries.Count -eq 0) {
        Write-ProfileLog 'Nenhum navegador adicional registrado foi encontrado para desinstalação.'
    }

    $AppxBrowsers = @()
    try {
        $AppxBrowsers = @(Get-AppxPackage -AllUsers -ErrorAction Stop | Where-Object {
            $_.Name -match '(?i)Firefox|Brave|Opera|Vivaldi|Chromium|TorBrowser|Yandex|Waterfox|DuckDuckGo|Google.*Chrome.*(Beta|Canary|Dev)|MicrosoftEdge.*(Beta|Canary|Dev)' -and
            $_.Name -notmatch '(?i)WebView|MicrosoftEdge(?!.*(?:Beta|Canary|Dev))'
        } | Sort-Object PackageFullName -Unique)
    }
    catch { Write-ProfileLog "Não foi possível consultar navegadores Appx instalados: $($_.Exception.Message)" 'ERROR' }
    foreach ($Package in $AppxBrowsers) {
        try {
            Remove-AppxPackage -Package $Package.PackageFullName -AllUsers -ErrorAction Stop
            Write-ProfileLog "Remoção de navegador Appx solicitada: $($Package.Name)"
        }
        catch { Write-ProfileLog "Não foi possível remover o pacote $($Package.Name): $($_.Exception.Message)" 'ERROR' }
    }

    $ProvisionedBrowsers = @()
    try {
        $ProvisionedBrowsers = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object {
            $_.DisplayName -match '(?i)Firefox|Brave|Opera|Vivaldi|Chromium|TorBrowser|Yandex|Waterfox|DuckDuckGo|Google.*Chrome.*(Beta|Canary|Dev)|MicrosoftEdge.*(Beta|Canary|Dev)' -and
            $_.DisplayName -notmatch '(?i)WebView|MicrosoftEdge(?!.*(?:Beta|Canary|Dev))'
        } | Sort-Object PackageName -Unique)
    }
    catch { Write-ProfileLog "Não foi possível consultar navegadores Appx provisionados: $($_.Exception.Message)" 'ERROR' }
    foreach ($Package in $ProvisionedBrowsers) {
        try {
            Remove-AppxProvisionedPackage -Online -PackageName $Package.PackageName -ErrorAction Stop | Out-Null
            Write-ProfileLog "Remoção de navegador provisionado solicitada: $($Package.DisplayName)"
        }
        catch { Write-ProfileLog "Não foi possível remover o pacote provisionado $($Package.DisplayName): $($_.Exception.Message)" 'ERROR' }
    }

    try {
        $InternetExplorer = Get-WindowsOptionalFeature -Online -FeatureName Internet-Explorer-Optional-amd64 -ErrorAction SilentlyContinue
        if ($InternetExplorer -and $InternetExplorer.State -eq 'Enabled') {
            Disable-WindowsOptionalFeature -Online -FeatureName Internet-Explorer-Optional-amd64 -NoRestart -ErrorAction Stop | Out-Null
            Write-ProfileLog 'Remoção do Internet Explorer solicitada. Reinicialização necessária.'
        }
    }
    catch { Write-ProfileLog "Não foi possível consultar/desativar o recurso Internet Explorer: $($_.Exception.Message)" }
}

if ($Restore) {
    try {
        $Principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Execute este script como Administrador.'
        }
        if (-not $script:PolicyBackupValid) { throw 'Não foi possível ler o backup original. A restauração foi interrompida sem alterar as políticas.' }
        Restore-ProfileSettings
    }
    catch {
        Write-ProfileLog "Erro durante a restauração do perfil: $($_.Exception.Message)" 'ERROR'
    }
    if ($Failures.Count -gt 0) { exit 2 }
    exit 0
}

if ($WifiMode -ne 'Apply') {
    try {
        $Principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Execute este script como Administrador.'
        }
        switch ($WifiMode) {
            'Release' { Release-ClassroomWifiFilter }
            'Forget' { Remove-OtherWifiProfiles }
            'Status' { Show-ClassroomStatus }
        }
    }
    catch { Write-ProfileLog "Falha no modo Wi-Fi ${WifiMode}: $($_.Exception.Message)" 'ERROR' }
    if ($Failures.Count -gt 0) { exit 2 }
    exit 0
}

try {
    $Principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Execute este script como Administrador.'
    }
    if (-not $script:PolicyBackupValid) { throw 'Não foi possível ler o backup original. A aplicação foi interrompida para preservar as configurações anteriores.' }

    Write-ProfileLog "Iniciando perfil da sala no computador $env:COMPUTERNAME."
    $Candidates = @(@('papel-de-parede', 'papel-de-parede.jpg', 'papel-de-parede.jpeg', 'papel-de-parede.png') | ForEach-Object {
        Join-Path $PSScriptRoot $_
    } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })

    if ($Candidates.Count -eq 1) {
        try {
            Add-Type -AssemblyName System.Drawing
            $Image = [System.Drawing.Image]::FromFile($Candidates[0])
            $ImageFormatGuid = $Image.RawFormat.Guid
            $Image.Dispose()
            $WallpaperFileName = [IO.Path]::GetFileName($Candidates[0])
            if (-not [IO.Path]::GetExtension($WallpaperFileName)) {
                if ($ImageFormatGuid -eq [System.Drawing.Imaging.ImageFormat]::Jpeg.Guid) { $WallpaperFileName += '.jpg' }
                elseif ($ImageFormatGuid -eq [System.Drawing.Imaging.ImageFormat]::Png.Guid) { $WallpaperFileName += '.png' }
                else { throw 'O arquivo sem extensão precisa conter uma imagem JPEG ou PNG.' }
            }
            New-Item -Path $WallpaperDirectory -ItemType Directory -Force | Out-Null
            $WallpaperPath = Join-Path $WallpaperDirectory $WallpaperFileName
            Save-WallpaperOriginal -Destination $WallpaperPath
            Copy-Item -LiteralPath $Candidates[0] -Destination $WallpaperPath -Force
            & icacls.exe $WallpaperPath /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' '*S-1-5-11:R' *> $null
            if ($LASTEXITCODE -ne 0) {
                Write-ProfileLog 'Não foi possível restringir a gravação do arquivo permanente do plano de fundo.' 'ERROR'
            }
            else {
                $script:WallpaperPath = $WallpaperPath
                $script:WallpaperReady = $true
                Write-ProfileLog "Imagem de fundo copiada para $WallpaperPath"
            }
        }
        catch {
            Write-ProfileLog "Imagem de fundo inválida ou inacessível em $($Candidates[0]): $($_.Exception.GetType().FullName) — $($_.Exception.Message)" 'ERROR'
        }
    }
    else {
        Write-ProfileLog 'Adicione exatamente um arquivo papel-de-parede (JPEG/PNG) ou papel-de-parede.jpg, .jpeg ou .png ao lado do script para fixar as imagens do Windows.' 'ERROR'
    }

    $ProfileSteps = @(
        @{ Name = 'restrição de Wi-Fi'; Action = { Set-ClassroomWifiFilter } },
        @{ Name = 'brilho máximo'; Action = { Set-ScreenBrightnessMaximum } },
        @{ Name = 'reconexão automática de Wi-Fi'; Action = { Set-WifiReconnectTask } },
        @{ Name = 'manutenção automática do brilho'; Action = { Set-ScreenBrightnessTask } },
        @{ Name = 'manutenção DDC/CI por usuário'; Action = { Set-DdcBrightnessLogonTasks } },
        @{ Name = 'política de senha'; Action = { Set-NonExpiringLocalPasswords } },
        @{ Name = 'remoção de navegadores'; Action = { Remove-OtherBrowsers } },
        @{ Name = 'políticas do computador'; Action = { Set-ComputerPolicies } },
        @{ Name = 'políticas dos navegadores'; Action = { Set-BrowserPolicies } },
        @{ Name = 'atalhos do portal SENAI'; Action = { New-SenaiBrowserShortcuts } },
        @{ Name = 'perfis de usuário'; Action = { Apply-PoliciesToAllProfiles } },
        @{ Name = 'AppLocker'; Action = { Set-AppLockerBaseline } }
    )
    foreach ($Step in $ProfileSteps) {
        try { & $($Step.Action) }
        catch { Write-ProfileLog "Falha ao aplicar $($Step.Name), linha $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message) — $($_.InvocationInfo.Line)" 'ERROR' }
    }

    Write-ProfileLog 'Perfil da sala aplicado, incluindo Wi-Fi oficial e senha local sem expiração. Reinicie a estação e confira as políticas antes da distribuição.'
}
catch {
    Write-ProfileLog "Erro durante a aplicação do perfil: $($_.Exception.Message)" 'ERROR'
}

if ($Failures.Count -gt 0) {
    exit 2
}
exit 0
