param(
    [ValidateSet('Apply', 'Restore', 'Status')][string]$Mode = 'Apply'
)

$ErrorActionPreference = 'Stop'
$LogDirectory = Join-Path $env:ProgramData 'VeyonInternetControl'
$LogPath = Join-Path $LogDirectory 'apps_instalacao.log'
$BackupPath = Join-Path $LogDirectory 'apps_instalacao_backup.json'
$Failures = [System.Collections.Generic.List[string]]::new()
$Warnings = [System.Collections.Generic.List[string]]::new()
$RegistryViews = if ([Environment]::Is64BitOperatingSystem) { @('Registry64', 'Registry32') } else { @('Registry32') }

$PolicyValues = @(
    @{ Path = 'SOFTWARE\Policies\Microsoft\Windows\Installer'; Name = 'DisableMSI'; Value = 1 },
    @{ Path = 'SOFTWARE\Policies\Microsoft\Windows\Installer'; Name = 'AlwaysInstallElevated'; Value = 0 },
    @{ Path = 'SOFTWARE\Policies\Microsoft\Windows\Appx'; Name = 'BlockNonAdminUserInstall'; Value = 1 },
    @{ Path = 'SOFTWARE\Policies\Microsoft\WindowsStore'; Name = 'RemoveWindowsStore'; Value = 1 }
)

$Principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Execute liberar_apps_bloquear_instalacao.ps1 como Administrador.'
}

New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null

function Write-AppPolicyLog {
    param([string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')

    $Line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -LiteralPath $LogPath -Value $Line -Encoding UTF8
    Write-Host $Line
    if ($Level -eq 'ERROR') { $Failures.Add($Message) }
    elseif ($Level -eq 'WARN') { $Warnings.Add($Message) }
}

function Get-RegistryBaseKey {
    param([string]$ViewName)

    $View = [Enum]::Parse([Microsoft.Win32.RegistryView], $ViewName)
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $View)
}

function Get-RegistrySnapshot {
    $Snapshot = [System.Collections.Generic.List[object]]::new()
    foreach ($ViewName in $RegistryViews) {
        foreach ($Policy in $PolicyValues) {
            $BaseKey = Get-RegistryBaseKey -ViewName $ViewName
            try {
                $Key = $BaseKey.OpenSubKey($Policy.Path, $false)
                $KeyExists = $null -ne $Key
                $Exists = $false
                $Kind = $null
                $Value = $null
                if ($Key) {
                    try {
                        $Exists = $Key.GetValueNames() -contains $Policy.Name
                        if ($Exists) {
                            $Kind = $Key.GetValueKind($Policy.Name).ToString()
                            $Value = $Key.GetValue($Policy.Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                            if ($Kind -in @('Binary', 'None')) { $Value = [Convert]::ToBase64String([byte[]]$Value) }
                        }
                    }
                    finally { $Key.Close() }
                }
                $Snapshot.Add([pscustomobject]@{
                    View = $ViewName
                    Path = $Policy.Path
                    Name = $Policy.Name
                    KeyExists = $KeyExists
                    Exists = $Exists
                    Kind = $Kind
                    Value = $Value
                })
            }
            finally { $BaseKey.Close() }
        }
    }
    return $Snapshot.ToArray()
}

function Save-OriginalState {
    if (Test-Path -LiteralPath $BackupPath -PathType Leaf) {
        try {
            $ExistingBackup = Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            if ([int]$ExistingBackup.Version -ne 1) { throw 'versão de backup não reconhecida' }
            return $ExistingBackup
        }
        catch { throw "O backup existente não é válido. Nenhuma política foi alterada: $($_.Exception.Message)" }
    }

    $AppLockerXml = $null
    $AppLockerAvailable = [bool](Get-Command Get-AppLockerPolicy -ErrorAction SilentlyContinue) -and [bool](Get-Command Set-AppLockerPolicy -ErrorAction SilentlyContinue)
    if ($AppLockerAvailable) {
        try { $AppLockerXml = [string](Get-AppLockerPolicy -Local -Xml -ErrorAction Stop) }
        catch { Write-AppPolicyLog "Não foi possível salvar a política AppLocker local; ela não será alterada: $($_.Exception.Message)" 'WARN' }
    }
    else { Write-AppPolicyLog 'Cmdlets do AppLocker indisponíveis; as políticas de instalação serão aplicadas, mas restrições externas de execução não poderão ser removidas por este script.' 'WARN' }

    $Backup = [pscustomobject]@{
        Version = 1
        Created = (Get-Date).ToString('o')
        RegistryValues = @(Get-RegistrySnapshot)
        AppLockerCaptured = -not [string]::IsNullOrWhiteSpace($AppLockerXml)
        AppLockerXml = $AppLockerXml
    }
    ConvertTo-Json -InputObject $Backup -Depth 12 | Set-Content -LiteralPath $BackupPath -Encoding UTF8
    Write-AppPolicyLog "Backup original criado em $BackupPath."
    return $Backup
}

function Set-RegistryPolicyValue {
    param([string]$ViewName, [string]$Path, [string]$Name, [int]$Value)

    $BaseKey = Get-RegistryBaseKey -ViewName $ViewName
    try {
        $Key = $BaseKey.CreateSubKey($Path)
        if (-not $Key) { throw "Não foi possível abrir HKLM\$Path." }
        try { $Key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]::DWord) }
        finally { $Key.Close() }
    }
    finally { $BaseKey.Close() }
}

function Restore-RegistryPolicyValue {
    param([pscustomobject]$Entry)

    $BaseKey = Get-RegistryBaseKey -ViewName ([string]$Entry.View)
    try {
        $Key = $BaseKey.CreateSubKey([string]$Entry.Path)
        if (-not $Key) { throw "Não foi possível abrir HKLM\$($Entry.Path)." }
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

function Get-AppLockerOpenPolicyXml {
    return @'
<AppLockerPolicy Version="1">
  <RuleCollection Type="Exe" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Script" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Msi" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Appx" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Dll" EnforcementMode="NotConfigured" />
</AppLockerPolicy>
'@
}

function Set-AppLockerPolicyFromXml {
    param([string]$Xml, [string]$Purpose)

    $TemporaryPolicyPath = Join-Path $env:TEMP ('apps_policy_' + [Guid]::NewGuid().ToString('N') + '.xml')
    try {
        Set-Content -LiteralPath $TemporaryPolicyPath -Value $Xml -Encoding UTF8
        Set-AppLockerPolicy -XmlPolicy $TemporaryPolicyPath -ErrorAction Stop
        Write-AppPolicyLog $Purpose
    }
    finally { Remove-Item -LiteralPath $TemporaryPolicyPath -Force -ErrorAction SilentlyContinue }
}

function Invoke-Apply {
    $Backup = Save-OriginalState
    if ($Backup.AppLockerCaptured -and -not (Get-Command Set-AppLockerPolicy -ErrorAction SilentlyContinue)) {
        throw 'O backup contém AppLocker, mas o cmdlet Set-AppLockerPolicy não está disponível. Nenhuma política de instalação foi alterada.'
    }

    if ($Backup.AppLockerCaptured) {
        Set-AppLockerPolicyFromXml -Xml (Get-AppLockerOpenPolicyXml) -Purpose 'Regras locais de execução do AppLocker removidas; todas as coleções locais ficaram sem regras.'
        try {
            [xml]$EffectivePolicy = Get-AppLockerPolicy -Effective -Xml -ErrorAction Stop
            $RemainingRules = @($EffectivePolicy.SelectNodes('/AppLockerPolicy/RuleCollection/*'))
            if ($RemainingRules.Count -gt 0) {
                Write-AppPolicyLog 'Ainda há regras AppLocker efetivas; elas podem vir de política de domínio ou MDM e continuar bloqueando aplicativos.' 'WARN'
            }
        }
        catch { Write-AppPolicyLog "Não foi possível confirmar a política AppLocker efetiva: $($_.Exception.Message)" 'WARN' }
    }
    else {
        Write-AppPolicyLog 'O AppLocker local não foi capturado e não será alterado; eventuais restrições de execução continuarão ativas.' 'WARN'
    }

    foreach ($ViewName in $RegistryViews) {
        foreach ($Policy in $PolicyValues) {
            Set-RegistryPolicyValue -ViewName $ViewName -Path $Policy.Path -Name $Policy.Name -Value $Policy.Value
        }
    }
    Write-AppPolicyLog 'Políticas de instalação aplicadas: MSI não gerenciado, instalação de pacotes Windows por não administradores e acesso à Microsoft Store bloqueados.'

    $OS = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($OS -and $OS.Caption -notmatch '(?i)Enterprise|Education|IoT') {
        Write-AppPolicyLog 'Esta edição do Windows pode não aplicar as políticas de MSIX/Appx e Microsoft Store; confirme a edição e as políticas efetivas.' 'WARN'
    }
    $Computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($Computer.PartOfDomain) {
        Write-AppPolicyLog 'O computador está em domínio; políticas de domínio ou MDM podem reaplicar bloqueios ou substituir estas configurações locais.' 'WARN'
    }
    Write-AppPolicyLog 'Aplicativos já instalados permanecem executáveis. Instaladores EXE próprios ou portáteis podem não ser bloqueados por políticas de MSI/Appx.' 'WARN'
    Write-AppPolicyLog 'O bloqueio da Microsoft Store também impede o acesso às atualizações de aplicativos distribuídas por ela enquanto a política estiver ativa.' 'WARN'
}

function Invoke-Restore {
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) {
        Write-AppPolicyLog 'Não há backup para restaurar.' 'WARN'
        return
    }
    try { $Backup = Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
    catch { throw "Backup inválido; nenhuma restauração foi feita: $($_.Exception.Message)" }
    if ([int]$Backup.Version -ne 1 -or -not $Backup.RegistryValues) { throw 'Backup incompleto ou de versão não reconhecida.' }

    foreach ($Entry in $Backup.RegistryValues) {
        try { Restore-RegistryPolicyValue -Entry $Entry }
        catch { Write-AppPolicyLog "Falha ao restaurar HKLM\$($Entry.Path)\$($Entry.Name) ($($Entry.View)): $($_.Exception.Message)" 'ERROR' }
    }

    if ($Backup.AppLockerCaptured) {
        if (-not (Get-Command Set-AppLockerPolicy -ErrorAction SilentlyContinue)) {
            Write-AppPolicyLog 'Não foi possível restaurar o AppLocker: Set-AppLockerPolicy não está disponível.' 'ERROR'
        }
        else {
            try { Set-AppLockerPolicyFromXml -Xml ([string]$Backup.AppLockerXml) -Purpose 'Política AppLocker local original restaurada.' }
            catch { Write-AppPolicyLog "Falha ao restaurar AppLocker: $($_.Exception.Message)" 'ERROR' }
        }
    }

    if ($Failures.Count -eq 0) {
        $ArchivePath = Join-Path $LogDirectory ('apps_instalacao_backup_restaurado_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.json')
        Move-Item -LiteralPath $BackupPath -Destination $ArchivePath -Force
        Write-AppPolicyLog "Valores originais restaurados. Backup arquivado em $ArchivePath."
    }
}

function Show-Status {
    foreach ($ViewName in $RegistryViews) {
        $BaseKey = Get-RegistryBaseKey -ViewName $ViewName
        try {
            Write-Host "Vista do Registro: $ViewName"
            foreach ($Policy in $PolicyValues) {
                $Key = $BaseKey.OpenSubKey($Policy.Path, $false)
                $Value = $null
                if ($Key) {
                    try { $Value = $Key.GetValue($Policy.Name, '<ausente>') }
                    finally { $Key.Close() }
                }
                else { $Value = '<ausente>' }
                Write-Host "  $($Policy.Name) = $Value"
            }
        }
        finally { $BaseKey.Close() }
    }
    if (Test-Path -LiteralPath $BackupPath) { Write-Host "Backup: $BackupPath" }
    else { Write-Host 'Backup: inexistente' }
}

try {
    switch ($Mode) {
        'Apply' { Invoke-Apply }
        'Restore' { Invoke-Restore }
        'Status' { Show-Status }
    }
}
catch { Write-AppPolicyLog "Falha no modo ${Mode}: $($_.Exception.Message)" 'ERROR' }

if ($Failures.Count -gt 0) {
    Write-Host "Concluído com erro(s). Consulte $LogPath. O backup foi mantido para restauração."
    exit 2
}
if ($Warnings.Count -gt 0) { Write-Host "Concluído com avisos. Log: $LogPath" }
else { Write-Host "Concluído. Log: $LogPath" }
exit 0
