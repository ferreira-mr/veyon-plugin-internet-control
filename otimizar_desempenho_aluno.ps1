param(
    [switch]$Restore,
    [switch]$Status
)

$ErrorActionPreference = 'Stop'
$LogDirectory = Join-Path $env:ProgramData 'VeyonInternetControl'
$LogPath = Join-Path $LogDirectory 'perfil_desempenho.log'
$BackupPath = Join-Path $LogDirectory 'perfil_desempenho_backup.json'
$PolicyValues = @(
    [pscustomobject]@{ Path = 'SOFTWARE\Policies\Microsoft\OneDrive'; Name = 'DisableNewAccountDetection'; Value = 1 },
    [pscustomobject]@{ Path = 'SOFTWARE\Policies\Microsoft\OneDrive'; Name = 'PreventNetworkTrafficPreUserSignIn'; Value = 1 },
    [pscustomobject]@{ Path = 'SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableWindowsConsumerFeatures'; Value = 1 },
    [pscustomobject]@{ Path = 'SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableConsumerAccountStateContent'; Value = 1 }
)
$Failures = [System.Collections.Generic.List[string]]::new()
New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null

function Write-PerformanceLog {
    param([string]$Message, [string]$Level = 'INFO')
    $Line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -LiteralPath $LogPath -Value $Line -Encoding UTF8
    Write-Host $Line
    if ($Level -eq 'ERROR') { $Failures.Add($Message) }
}

function Get-PolicyKey {
    param([string]$Path, [string]$ViewName, [bool]$Writable)
    $Hive = [Microsoft.Win32.RegistryHive]::LocalMachine
    $View = [Microsoft.Win32.RegistryView]::$ViewName
    $BaseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, $View)
    try {
        if ($Writable) { return $BaseKey.CreateSubKey($Path) }
        return $BaseKey.OpenSubKey($Path, $false)
    }
    finally { $BaseKey.Close() }
}

function Save-OriginalPolicyValues {
    if (Test-Path -LiteralPath $BackupPath) {
        try {
            $SavedValues = @(Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json)
            $SavedKeys = @($SavedValues | ForEach-Object { "$($_.Path)|$($_.Name)|$($_.View)" })
            foreach ($Policy in $PolicyValues) {
                foreach ($ViewName in @('Registry64', 'Registry32')) {
                    $SavedKey = "$($Policy.Path)|$($Policy.Name)|$ViewName"
                    if ($SavedKey -in $SavedKeys) { continue }

                    $Key = Get-PolicyKey -Path $Policy.Path -ViewName $ViewName -Writable $false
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
                    $SavedValues += [pscustomobject]@{
                        Path = $Policy.Path
                        Name = $Policy.Name
                        View = $ViewName
                        Exists = $Exists
                        Kind = $Kind
                        Value = $Value
                    }
                }
            }
            ConvertTo-Json -InputObject @($SavedValues) -Depth 8 | Set-Content -LiteralPath $BackupPath -Encoding UTF8
            return $true
        }
        catch {
            Write-PerformanceLog "Backup inválido, políticas não aplicadas: $($_.Exception.Message)" 'ERROR'
            return $false
        }
    }

    $SavedValues = [System.Collections.Generic.List[object]]::new()
    foreach ($Policy in $PolicyValues) {
        foreach ($ViewName in @('Registry64', 'Registry32')) {
            try {
                $Key = Get-PolicyKey -Path $Policy.Path -ViewName $ViewName -Writable $false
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
                $SavedValues.Add([pscustomobject]@{
                    Path = $Policy.Path
                    Name = $Policy.Name
                    View = $ViewName
                    Exists = $Exists
                    Kind = $Kind
                    Value = $Value
                })
            }
            catch {
                Write-PerformanceLog "Não foi possível salvar $($Policy.Name) em ${ViewName}: $($_.Exception.Message)" 'ERROR'
                return $false
            }
        }
    }
    ConvertTo-Json -InputObject @($SavedValues) -Depth 8 | Set-Content -LiteralPath $BackupPath -Encoding UTF8
    return $true
}

function Set-PerformancePolicies {
    if (-not (Save-OriginalPolicyValues)) { return }
    foreach ($Policy in $PolicyValues) {
        foreach ($ViewName in @('Registry64', 'Registry32')) {
            try {
                $Key = Get-PolicyKey -Path $Policy.Path -ViewName $ViewName -Writable $true
                if (-not $Key) { throw "Não foi possível criar $($Policy.Path)." }
                try { $Key.SetValue($Policy.Name, [int]$Policy.Value, [Microsoft.Win32.RegistryValueKind]::DWord) }
                finally { $Key.Close() }
            }
            catch { Write-PerformanceLog "Falha ao aplicar $($Policy.Name) em ${ViewName}: $($_.Exception.Message)" 'ERROR' }
        }
    }
    Write-PerformanceLog 'Convites para conta pessoal e inicialização do OneDrive antes do primeiro acesso, além do conteúdo promocional do Windows, foram desativados. Contas escolares já configuradas continuam sincronizando.'
}

function Restore-PerformancePolicies {
    if (-not (Test-Path -LiteralPath $BackupPath)) {
        Write-PerformanceLog 'Não existe backup para restaurar.' 'ERROR'
        return
    }
    try { $SavedValues = @(Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { Write-PerformanceLog "Backup inválido, restauração interrompida: $($_.Exception.Message)" 'ERROR'; return }

    foreach ($Saved in $SavedValues) {
        try {
            $Key = Get-PolicyKey -Path $Saved.Path -ViewName $Saved.View -Writable $true
            if (-not $Key) { throw "Não foi possível abrir $($Saved.Path)." }
            try {
                if (-not $Saved.Exists) {
                    $Key.DeleteValue($Saved.Name, $false)
                }
                else {
                    $Kind = [Enum]::Parse([Microsoft.Win32.RegistryValueKind], [string]$Saved.Kind)
                    $Value = $Saved.Value
                    switch ([string]$Saved.Kind) {
                        { $_ -in @('Binary', 'None') } { $Value = [Convert]::FromBase64String([string]$Saved.Value) }
                        'DWord' { $Value = [int]$Saved.Value }
                        'QWord' { $Value = [long]$Saved.Value }
                        'MultiString' { $Value = [string[]]@($Saved.Value) }
                    }
                    $Key.SetValue($Saved.Name, $Value, $Kind)
                }
            }
            finally { $Key.Close() }
        }
        catch { Write-PerformanceLog "Falha ao restaurar $($Saved.Name) em $($Saved.View): $($_.Exception.Message)" 'ERROR' }
    }

    if ($Failures.Count -eq 0) {
        Remove-Item -LiteralPath $BackupPath -Force
        Write-PerformanceLog 'Políticas originais restauradas.'
    }
}

try {
    $Principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Execute este script como Administrador.' }

    if ($Status) {
        foreach ($Policy in $PolicyValues) {
            foreach ($ViewName in @('Registry64', 'Registry32')) {
                $Key = Get-PolicyKey -Path $Policy.Path -ViewName $ViewName -Writable $false
                $Value = if ($Key) { $Key.GetValue($Policy.Name, '<ausente>') } else { '<ausente>' }
                if ($Key) { $Key.Close() }
                Write-Host "$ViewName $($Policy.Name) = $Value"
            }
        }
        Write-Host "OneDrive em execução: $([bool](Get-Process OneDrive -ErrorAction SilentlyContinue))"
    }
    elseif ($Restore) {
        Restore-PerformancePolicies
    }
    else {
        Set-PerformancePolicies
    }
}
catch { Write-PerformanceLog "Erro no perfil de desempenho: $($_.Exception.Message)" 'ERROR' }

if ($Failures.Count -gt 0) { exit 2 }
exit 0
