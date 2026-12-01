param(
    [ValidateSet('Apply', 'Restore', 'Status')][string]$Mode = 'Apply',
    [string]$Ssid = 'WIFI_CE368_SENAI'
)

$ErrorActionPreference = 'Stop'
$LogDirectory = Join-Path $env:ProgramData 'VeyonInternetControl'
$LogPath = Join-Path $LogDirectory 'bloqueia-wifi.log'
$BackupPath = Join-Path $LogDirectory 'bloqueia-wifi_backup.json'
$Failures = [System.Collections.Generic.List[string]]::new()
$Warnings = [System.Collections.Generic.List[string]]::new()
$script:OriginalValues = [System.Collections.ArrayList]::new()
$script:RegistryViews = if ([Environment]::Is64BitOperatingSystem) { @('Registry64', 'Registry32') } else { @('Registry32') }

$Principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Execute bloqueia-wifi.ps1 em um PowerShell aberto como Administrador.'
}

New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null

function Write-WifiLog {
    param([string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')

    $Line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -LiteralPath $LogPath -Value $Line -Encoding UTF8
    Write-Host $Line
    if ($Level -eq 'ERROR') { $Failures.Add($Message) }
    elseif ($Level -eq 'WARN') { $Warnings.Add($Message) }
}

function Get-RegistryBaseKey {
    param([string]$HiveName, [string]$ViewName)

    $Hive = switch ($HiveName) {
        'HKLM' { [Microsoft.Win32.RegistryHive]::LocalMachine }
        'HKU' { [Microsoft.Win32.RegistryHive]::Users }
        default { throw "Hive de Registro não permitido: $HiveName" }
    }
    $View = [Enum]::Parse([Microsoft.Win32.RegistryView], $ViewName)
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, $View)
}

function Get-ProfileHive {
    param([pscustomobject]$Profile)

    if (Test-Path -LiteralPath "Registry::HKEY_USERS\$($Profile.Identity)") {
        return [pscustomobject]@{ MountName = $Profile.Identity; MountedHere = $false }
    }

    $HiveFile = Join-Path $Profile.Path 'NTUSER.DAT'
    if (-not (Test-Path -LiteralPath $HiveFile -PathType Leaf)) {
        throw "Hive do perfil indisponível: $HiveFile"
    }

    $MountName = 'BloqueiaWifi_' + [Guid]::NewGuid().ToString('N')
    & reg.exe load "HKU\$MountName" $HiveFile *> $null
    if ($LASTEXITCODE -ne 0) { throw "Não foi possível carregar o perfil $($Profile.Identity)." }
    return [pscustomobject]@{ MountName = $MountName; MountedHere = $true }
}

function Close-ProfileHive {
    param([pscustomobject]$HiveInfo)

    if ($HiveInfo -and $HiveInfo.MountedHere) {
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        & reg.exe unload "HKU\$($HiveInfo.MountName)" *> $null
        if ($LASTEXITCODE -ne 0) { Write-WifiLog "Não foi possível descarregar o hive $($HiveInfo.MountName). Reinicie a estação se ele continuar montado." 'WARN' }
    }
}

function Get-StandardUserProfiles {
    Import-Module Microsoft.PowerShell.LocalAccounts -ErrorAction Stop
    $AdminGroup = Get-LocalGroup -SID ([System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')) -ErrorAction Stop
    $AdminSids = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($Member in (Get-LocalGroupMember -Group $AdminGroup.Name -ErrorAction Stop)) {
        if ($Member.SID) { [void]$AdminSids.Add($Member.SID.Value) }
    }

    $LocalSids = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($Account in (Get-CimInstance -ClassName Win32_UserAccount -Filter 'LocalAccount=True' -ErrorAction Stop)) {
        if ($Account.SID) { [void]$LocalSids.Add([string]$Account.SID) }
    }

    $Profiles = [System.Collections.Generic.List[object]]::new()
    $ProfileList = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    foreach ($Key in (Get-ChildItem -LiteralPath $ProfileList -ErrorAction Stop)) {
        $Sid = [string]$Key.PSChildName
        if ($Sid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$') { continue }
        if (-not $LocalSids.Contains($Sid) -or $AdminSids.Contains($Sid)) { continue }

        $ProfilePath = (Get-ItemProperty -LiteralPath $Key.PSPath -Name ProfileImagePath -ErrorAction SilentlyContinue).ProfileImagePath
        if (-not $ProfilePath) { continue }
        $ProfilePath = [Environment]::ExpandEnvironmentVariables([string]$ProfilePath)
        if (-not (Test-Path -LiteralPath $ProfilePath -PathType Container)) { continue }
        $Profiles.Add([pscustomobject]@{ Identity = $Sid; Path = $ProfilePath })
    }

    return $Profiles.ToArray()
}

function Read-OriginalValues {
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) { return }
    try {
        $SavedValues = @(Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop)
        foreach ($SavedValue in $SavedValues) { [void]$script:OriginalValues.Add($SavedValue) }
    }
    catch { throw "Backup de Wi-Fi inválido. Nenhuma política foi alterada: $($_.Exception.Message)" }
}

function Save-OriginalRegistryValue {
    param(
        [string]$HiveName,
        [string]$Identity,
        [string]$MountedRoot,
        [string]$Path,
        [string]$Name,
        [string]$ViewName
    )

    $UniqueKey = "$HiveName|$Identity|$Path|$Name|$ViewName"
    foreach ($Existing in $script:OriginalValues) {
        if ($Existing.UniqueKey -eq $UniqueKey) { return }
    }

    $BaseKey = Get-RegistryBaseKey -HiveName $HiveName -ViewName $ViewName
    $FullPath = if ($HiveName -eq 'HKU') { "$MountedRoot\$Path" } else { $Path }
    $Key = $BaseKey.OpenSubKey($FullPath, $false)
    $Exists = $false
    $Kind = $null
    $Value = $null
    if ($Key) {
        try {
            $Exists = $Key.GetValueNames() -contains $Name
            if ($Exists) {
                $Kind = $Key.GetValueKind($Name).ToString()
                $Value = $Key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                if ($Kind -in @('Binary', 'None')) { $Value = [Convert]::ToBase64String([byte[]]$Value) }
            }
        }
        finally { $Key.Close() }
    }
    $BaseKey.Close()

    [void]$script:OriginalValues.Add([pscustomobject]@{
        UniqueKey = $UniqueKey
        Hive = $HiveName
        Identity = $Identity
        Path = $Path
        Name = $Name
        View = $ViewName
        Exists = $Exists
        Kind = $Kind
        Value = $Value
    })
    ConvertTo-Json -InputObject @($script:OriginalValues) -Depth 12 | Set-Content -LiteralPath $BackupPath -Encoding UTF8
}

function Set-PolicyValue {
    param(
        [string]$HiveName,
        [string]$Identity,
        [string]$MountedRoot,
        [string]$Path,
        [string]$Name,
        [Parameter(Mandatory)]$Value,
        [ValidateSet('DWord', 'String')][string]$Kind = 'DWord'
    )

    foreach ($ViewName in $script:RegistryViews) {
        Save-OriginalRegistryValue -HiveName $HiveName -Identity $Identity -MountedRoot $MountedRoot -Path $Path -Name $Name -ViewName $ViewName
        $BaseKey = Get-RegistryBaseKey -HiveName $HiveName -ViewName $ViewName
        try {
            $FullPath = if ($HiveName -eq 'HKU') { "$MountedRoot\$Path" } else { $Path }
            $Key = $BaseKey.CreateSubKey($FullPath)
            if (-not $Key) { throw "Não foi possível abrir $HiveName\$FullPath." }
            try { $Key.SetValue($Name, $Value, [Enum]::Parse([Microsoft.Win32.RegistryValueKind], $Kind)) }
            finally { $Key.Close() }
        }
        finally { $BaseKey.Close() }
    }
}

function Get-SettingsVisibilityValue {
    param([string]$CurrentValue)

    $PageId = 'network-wifi'
    if ([string]::IsNullOrWhiteSpace($CurrentValue)) { return "hide:$PageId" }
    $CurrentValue = $CurrentValue.Trim()
    if ($CurrentValue.StartsWith('hide:', [StringComparison]::OrdinalIgnoreCase)) {
        $Pages = @($CurrentValue.Substring(5).Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if (-not ($Pages | Where-Object { $_.Trim().Equals($PageId, [StringComparison]::OrdinalIgnoreCase) })) { $Pages += $PageId }
        return 'hide:' + ($Pages -join ';')
    }
    if ($CurrentValue.StartsWith('showonly:', [StringComparison]::OrdinalIgnoreCase)) {
        $Pages = @($CurrentValue.Substring(9).Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Where-Object { -not $_.Trim().Equals($PageId, [StringComparison]::OrdinalIgnoreCase) })
        if ($Pages.Count -eq 0) { return 'showonly:about' }
        return 'showonly:' + ($Pages -join ';')
    }
    throw "SettingsPageVisibility possui formato não reconhecido: $CurrentValue"
}

function Get-ConnectedWifiSsid {
    $Output = (& netsh.exe wlan show interfaces 2>&1 | Out-String)
    $Matches = [regex]::Matches($Output, '(?im)^\s*SSID\s*:\s*(?<ssid>.*?)\s*$')
    foreach ($Match in $Matches) {
        $Value = $Match.Groups['ssid'].Value.Trim()
        if ($Value) { return $Value }
    }
    return ''
}

function Connect-ToSchoolWifi {
    $ConnectedSsid = Get-ConnectedWifiSsid
    if ($ConnectedSsid -ceq $Ssid) {
        Write-WifiLog "Já conectado à rede '$Ssid'."
        return
    }

    $null = & netsh.exe wlan show profile "name=$Ssid" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "O perfil Wi-Fi '$Ssid' não está disponível para todos os usuários deste computador. Nenhuma política de bloqueio foi aplicada." }

    $Output = @(& netsh.exe wlan connect "name=$Ssid" 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "Falha ao iniciar a conexão com '$Ssid': $($Output -join ' ')" }
    for ($Attempt = 0; $Attempt -lt 15; $Attempt++) {
        Start-Sleep -Seconds 2
        if ((Get-ConnectedWifiSsid) -ceq $Ssid) {
            Write-WifiLog "Conectado à rede Wi-Fi '$Ssid'."
            return
        }
    }
    throw "O Windows aceitou o pedido, mas não confirmou a conexão a '$Ssid'. As políticas não foram aplicadas."
}

function Restore-RegistryValue {
    param([pscustomobject]$Entry, [string]$MountedRoot)

    $BaseKey = Get-RegistryBaseKey -HiveName ([string]$Entry.Hive) -ViewName ([string]$Entry.View)
    try {
        $FullPath = if ($Entry.Hive -eq 'HKU') { "$MountedRoot\$($Entry.Path)" } else { [string]$Entry.Path }
        $Key = $BaseKey.CreateSubKey($FullPath)
        if (-not $Key) { throw "Não foi possível abrir $FullPath." }
        try {
            if (-not [bool]$Entry.Exists) {
                $Key.DeleteValue([string]$Entry.Name, $false)
                return
            }
            $Kind = [Enum]::Parse([Microsoft.Win32.RegistryValueKind], [string]$Entry.Kind)
            $Value = $Entry.Value
            switch ([string]$Entry.Kind) {
                'Binary' { $Value = [Convert]::FromBase64String([string]$Entry.Value) }
                'None' { $Value = [Convert]::FromBase64String([string]$Entry.Value) }
                'DWord' { $Value = [int]$Entry.Value }
                'QWord' { $Value = [long]$Entry.Value }
                'MultiString' { $Value = [string[]]@($Entry.Value) }
            }
            $Key.SetValue([string]$Entry.Name, $Value, $Kind)
        }
        finally { $Key.Close() }
    }
    finally { $BaseKey.Close() }
}

function Invoke-Restore {
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) {
        Write-WifiLog 'Não há backup de políticas para restaurar.' 'WARN'
        return
    }
    Read-OriginalValues
    if ($script:OriginalValues.Count -eq 0) { throw 'O backup de Wi-Fi está vazio; nenhuma alteração foi feita.' }

    foreach ($Entry in $script:OriginalValues | Where-Object Hive -eq 'HKLM') {
        try { Restore-RegistryValue -Entry $Entry -MountedRoot '' }
        catch { Write-WifiLog "Falha ao restaurar HKLM\$($Entry.Path)\$($Entry.Name): $($_.Exception.Message)" 'ERROR' }
    }

    $UserGroups = $script:OriginalValues | Where-Object Hive -eq 'HKU' | Group-Object Identity
    foreach ($Group in $UserGroups) {
        $Identity = [string]$Group.Name
        $ProfileKey = Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Identity" -Name ProfileImagePath -ErrorAction SilentlyContinue
        $ProfilePath = if ($ProfileKey) { [Environment]::ExpandEnvironmentVariables([string]$ProfileKey.ProfileImagePath) } else { $null }
        if (-not $ProfilePath) {
            Write-WifiLog "Caminho do perfil $Identity não encontrado; políticas preservadas no backup." 'ERROR'
            continue
        }
        $Profile = [pscustomobject]@{ Identity = $Identity; Path = $ProfilePath }
        $HiveInfo = $null
        try {
            $HiveInfo = Get-ProfileHive -Profile $Profile
            foreach ($Entry in $Group.Group) { Restore-RegistryValue -Entry $Entry -MountedRoot $HiveInfo.MountName }
        }
        catch { Write-WifiLog "Falha ao restaurar o perfil ${Identity}: $($_.Exception.Message)" 'ERROR' }
        finally { Close-ProfileHive -HiveInfo $HiveInfo }
    }

    if ($Failures.Count -eq 0) {
        $RestoredBackup = Join-Path $LogDirectory ('bloqueia-wifi_backup_restaurado_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.json')
        Move-Item -LiteralPath $BackupPath -Destination $RestoredBackup -Force
        Write-WifiLog "Políticas de Wi-Fi restauradas. Backup arquivado em $RestoredBackup."
    }
}

function Invoke-Apply {
    if ([string]::IsNullOrWhiteSpace($Ssid)) { throw 'Informe um SSID válido.' }
    if (Test-Path -LiteralPath $BackupPath -PathType Leaf) { Read-OriginalValues }
    Connect-ToSchoolWifi

    $Targets = @(Get-StandardUserProfiles)
    if ($Targets.Count -eq 0) { throw 'Nenhuma conta local padrão com perfil neste computador foi encontrada. Nenhuma política foi aplicada.' }

    $Win11QuickSettingsPolicy = [Environment]::OSVersion.Version.Build -ge 22621
    foreach ($Profile in $Targets) {
        $HiveInfo = $null
        try {
            $HiveInfo = Get-ProfileHive -Profile $Profile
            $ExplorerPath = 'Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'
            $WindowsExplorerPolicyPath = 'Software\Policies\Microsoft\Windows\Explorer'
            $PolicyPath = 'Software\Policies\Microsoft\Windows\Network Connections'
            $BaseKey = Get-RegistryBaseKey -HiveName 'HKU' -ViewName 'Registry64'
            try {
                $UserKey = $BaseKey.OpenSubKey("$($HiveInfo.MountName)\$ExplorerPath", $false)
                $Visibility = $null
                if ($UserKey) {
                    try { $Visibility = [string]$UserKey.GetValue('SettingsPageVisibility', '') }
                    finally { $UserKey.Close() }
                }
            }
            finally { $BaseKey.Close() }

            $Visibility = Get-SettingsVisibilityValue -CurrentValue $Visibility
            Set-PolicyValue -HiveName 'HKU' -Identity $Profile.Identity -MountedRoot $HiveInfo.MountName -Path $ExplorerPath -Name 'SettingsPageVisibility' -Value $Visibility -Kind String
            Set-PolicyValue -HiveName 'HKU' -Identity $Profile.Identity -MountedRoot $HiveInfo.MountName -Path $ExplorerPath -Name 'HideSCANetwork' -Value 1
            Set-PolicyValue -HiveName 'HKU' -Identity $Profile.Identity -MountedRoot $HiveInfo.MountName -Path $ExplorerPath -Name 'NoNetworkConnections' -Value 1
            if ($Win11QuickSettingsPolicy) {
                Set-PolicyValue -HiveName 'HKU' -Identity $Profile.Identity -MountedRoot $HiveInfo.MountName -Path $WindowsExplorerPolicyPath -Name 'DisableControlCenter' -Value 1
            }
            Set-PolicyValue -HiveName 'HKU' -Identity $Profile.Identity -MountedRoot $HiveInfo.MountName -Path $PolicyPath -Name 'NC_LanProperties' -Value 1
            Write-WifiLog "Bloqueio aplicado ao perfil $($Profile.Identity) ($($Profile.Path))."
        }
        catch { Write-WifiLog "Falha ao configurar o perfil $($Profile.Identity): $($_.Exception.Message)" 'ERROR' }
        finally { Close-ProfileHive -HiveInfo $HiveInfo }
    }

    $MachinePolicyPath = 'SOFTWARE\Policies\Microsoft\Windows\System'
    Set-PolicyValue -HiveName 'HKLM' -Identity 'Machine' -MountedRoot '' -Path $MachinePolicyPath -Name 'DontDisplayNetworkSelectionUI' -Value 1
    if ($Win11QuickSettingsPolicy) {
        Write-WifiLog 'Windows 11 22H2 ou posterior: o painel inteiro de Configurações Rápidas será ocultado para contas padrão (inclui Wi-Fi, volume e brilho).' 'WARN'
    }
    Write-WifiLog "Políticas aplicadas às contas locais padrão existentes; o Wi-Fi '$Ssid' permanece conectado e nenhum perfil salvo foi apagado. Execute novamente após criar outra conta padrão."
    Write-WifiLog 'Faça logoff e entre novamente na conta padrão. No Windows 11, reinicie a estação para garantir a remoção do painel de Configurações Rápidas.'
}

try {
    switch ($Mode) {
        'Status' {
            Write-Host "SSID conectado: $(Get-ConnectedWifiSsid)"
            if (Test-Path -LiteralPath $BackupPath) { Write-Host "Backup de restauração: $BackupPath" }
            else { Write-Host 'Nenhum backup de políticas encontrado.' }
        }
        'Restore' { Invoke-Restore }
        'Apply' { Invoke-Apply }
    }
}
catch { Write-WifiLog "Falha no modo ${Mode}: $($_.Exception.Message)" 'ERROR' }

if ($Failures.Count -gt 0) {
    Write-Host "Concluído com erro(s). Confira $LogPath. O backup foi mantido, se já havia sido criado."
    exit 2
}
if ($Warnings.Count -gt 0) { Write-Host "Concluído com avisos. Log: $LogPath" }
else { Write-Host "Concluído. Log: $LogPath" }
exit 0
