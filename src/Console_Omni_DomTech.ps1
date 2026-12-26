#Requires -Version 5.1
<#
Console Omni DomTech 7.1.6
Central de diagnóstico, pós-formatação e manutenção de bancada.
Autor da ferramenta original: Dom / DomTech.
Revisão 7.1.6: segurança operacional, logs, validações e acabamento.
#>
[CmdletBinding()]
param(
    [switch]$DiagnosticoRapido
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$script:Version = '7.1.6'
$script:AppName = 'Console Omni DomTech'
$script:Company = 'DomTech Soluções Tecnológicas'
$script:Phone = '(11) 95068-3066'
$script:Hours = 'Segunda a sábado, das 08h às 17h'
$script:BaseDir = Join-Path $env:ProgramData 'DomTech\ConsoleOmni'
$script:LogDir = Join-Path $script:BaseDir 'logs'
$script:StateFile = Join-Path $script:BaseDir 'state.json'
$script:LogFile = Join-Path $script:LogDir ('console-omni-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$script:Snapshot = $null
$script:SnapshotAt = $null

foreach ($dir in @($script:BaseDir, $script:LogDir)) {
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
}

try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    $Host.UI.RawUI.WindowTitle = "$script:AppName $script:Version"
    if ($Host.UI.RawUI.BufferSize.Width -lt 110) {
        $size = $Host.UI.RawUI.BufferSize
        $size.Width = 110
        $Host.UI.RawUI.BufferSize = $size
    }
} catch { }

function Write-Log {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [ValidateSet('INFO','OK','WARN','ERROR','ACTION')][string]$Level = 'INFO'
    )
    $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try { Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8 } catch { }
}

function Write-Color {
    param(
        [string]$Text = '',
        [ConsoleColor]$Color = [ConsoleColor]::White,
        [switch]$NoNewline
    )
    if ($NoNewline) { Write-Host $Text -ForegroundColor $Color -NoNewline }
    else { Write-Host $Text -ForegroundColor $Color }
}

function Write-Section {
    param([Parameter(Mandatory = $true)][string]$Title)
    Write-Host ''
    Write-Color ('=' * 96) DarkCyan
    Write-Color "  $Title" Cyan
    Write-Color ('=' * 96) DarkCyan
    Write-Host ''
    Write-Log $Title 'ACTION'
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Confirm-Action {
    param(
        [Parameter(Mandatory = $true)][string]$Question,
        [switch]$DefaultYes
    )
    $suffix = if ($DefaultYes) { '[S/n]' } else { '[s/N]' }
    while ($true) {
        $answer = Read-Host "  $Question $suffix"
        if ([string]::IsNullOrWhiteSpace($answer)) { return [bool]$DefaultYes }
        switch -Regex ($answer.Trim()) {
            '^(s|sim|y|yes)$' { return $true }
            '^(n|nao|não|no)$' { return $false }
            default { Write-Color '  Responda S ou N.' Yellow }
        }
    }
}

function Confirm-Typed {
    param(
        [Parameter(Mandatory = $true)][string]$Word,
        [Parameter(Mandatory = $true)][string]$Warning
    )
    Write-Color "  ATENÇÃO: $Warning" Yellow
    $answer = Read-Host "  Digite $Word para continuar"
    return ($answer.Trim() -ieq $Word)
}

function Pause-Menu {
    Write-Host ''
    [void](Read-Host '  Pressione Enter para voltar ao menu')
}

function Invoke-Native {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [Parameter(Mandatory = $true)][string]$Description,
        [int[]]$SuccessCodes = @(0),
        [switch]$Quiet
    )
    Write-Color "  > $Description" Cyan
    Write-Log ("Executando: {0} {1}" -f $FilePath, ($Arguments -join ' ')) 'ACTION'
    $previousEncoding = [Console]::OutputEncoding
    try {
        try { [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding(850) } catch { }
        if ($Quiet) { $nativeOutput = @(& $FilePath @Arguments 2>&1 | ForEach-Object { [string]$_ }) } else { & $FilePath @Arguments | Out-Host }
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = 0 }
    } catch {
        try { [Console]::OutputEncoding = $previousEncoding } catch { }
        Write-Color "  Falha ao executar: $($_.Exception.Message)" Red
        Write-Log "Falha em $Description : $($_.Exception.Message)" 'ERROR'
        $script:LastNativeCode = -1
        return $false
    }
    try { [Console]::OutputEncoding = $previousEncoding } catch { }
    $script:LastNativeCode = $code
    if ($SuccessCodes -contains $code) {
        Write-Color "  Concluído (código $code)." Green
        Write-Log "$Description concluído com código $code." 'OK'
        return $true
    }
    Write-Color ("  Terminou com código {0} (0x{1:X8}). Detalhes no log." -f $code, ($code -band 0xffffffff)) Yellow
    Write-Log "$Description terminou com código $code. $(if ($Quiet) { $nativeOutput -join ' | ' })" 'WARN'
    return $false
}

function Format-Duration {
    param([double]$Seconds)
    $total = [Math]::Round($Seconds)
    if ($total -lt 60) { return "$total s" }
    return ('{0} min {1} s' -f [Math]::Floor($total / 60), ($total % 60))
}

function Invoke-DismClean {
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [Parameter(Mandatory = $true)][string]$Description,
        [switch]$Analyze
    )
    Write-Color "  > $Description" Cyan
    Write-Log ("Executando DISM: {0}" -f ($Arguments -join ' ')) 'ACTION'
    $started = Get-Date
    $output = [System.Collections.Generic.List[string]]::new()
    $previousEncoding = [Console]::OutputEncoding
    try {
        try { [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding(850) } catch { }
        & DISM.exe @Arguments /English 2>&1 | ForEach-Object {
            $line = ([string]$_).Replace("`0", '')
            $output.Add($line)
            if ($line -match '(\d+(?:\.\d+)?)%') {
                Write-Host ("`r  Progresso: {0}% | {1}   " -f $matches[1], (Format-Duration ((Get-Date) - $started).TotalSeconds)) -NoNewline -ForegroundColor DarkCyan
            }
        }
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = 0 }
    } catch {
        $code = -1
        $output.Add($_.Exception.Message)
    } finally {
        try { [Console]::OutputEncoding = $previousEncoding } catch { }
    }
    Write-Host "`r                                  `r" -NoNewline
    $script:LastNativeCode = $code
    $elapsed = [Math]::Round(((Get-Date) - $started).TotalSeconds)
    if ($code -ne 0) {
        Write-Color "  DISM terminou com código $code. Detalhes registrados no log." Yellow
        Write-Log ("DISM falhou ({0}): {1}" -f $code, ($output -join ' | ')) 'WARN'
        return $false
    }
    if ($Analyze) {
        $fields = [ordered]@{
            'Windows Explorer Reported Size of Component Store' = 'Tamanho reportado da loja de componentes'
            'Actual Size of Component Store' = 'Tamanho real da loja de componentes'
            'Shared with Windows' = 'Compartilhado com o Windows'
            'Backups and Disabled Features' = 'Backups e recursos desativados'
            'Cache and Temporary Data' = 'Cache e dados temporários'
            'Date of Last Cleanup' = 'Última limpeza'
            'Number of Reclaimable Packages' = 'Pacotes recuperáveis'
            'Component Store Cleanup Recommended' = 'Limpeza recomendada'
        }
        foreach ($field in $fields.GetEnumerator()) {
            $match = $output | Where-Object { $_ -match ('^' + [regex]::Escape($field.Key) + '\s*:\s*(.+)$') } | Select-Object -First 1
            if ($match -and $match -match ':\s*(.+)$') {
                $value = $matches[1].Trim() -replace 'Yes$', 'Sim' -replace 'No$', 'Não'
                if ($field.Key -eq 'Date of Last Cleanup') { $value = Format-DateValue $value }
                Write-Host ("  {0}: {1}" -f $field.Value, $value)
            }
        }
    }
    if (-not $Analyze) {
        $joined = $output -join "`n"
        $result = if ($joined -match 'No component store corruption detected') { 'nenhuma corrupção detectada na loja de componentes' }
            elseif ($joined -match 'The component store is repairable') { 'corrupção reparável detectada na loja de componentes' }
            elseif ($joined -match 'The restore operation completed successfully') { 'loja de componentes restaurada com sucesso' }
            elseif ($joined -match 'The operation completed successfully') { 'operação concluída com sucesso' }
            else { $null }
        if ($result) { Write-Host "    Resultado: $result."; Write-Log "$Description resultado: $result" 'OK' }
    }
    Write-Color ("  Concluído em {0}." -f (Format-Duration $elapsed)) Green
    Write-Log "$Description concluído em $elapsed segundo(s)." 'OK'
    return $true
}

function Invoke-PingClean {
    param([Parameter(Mandatory = $true)][string]$Target, [Parameter(Mandatory = $true)][string]$Description)
    Write-Color "  > $Description" Cyan
    $previousEncoding = [Console]::OutputEncoding
    try {
        try { [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding(850) } catch { }
        $output = @(& ping.exe -n 4 $Target 2>&1 | ForEach-Object { [string]$_ })
        $code = $LASTEXITCODE
    } catch { $output = @($_.Exception.Message); $code = -1 }
    finally { try { [Console]::OutputEncoding = $previousEncoding } catch { } }
    $script:LastNativeCode = $code
    $times = @($output | ForEach-Object { if ($_ -match 'tempo[=<](\d+)ms|time[=<](\d+)ms') { [int]($matches[1] + $matches[2]) } })
    $lossLine = $output | Where-Object { $_ -match '\((\d+)% de perda\)|\((\d+)% loss\)' } | Select-Object -First 1
    $loss = if ($lossLine -match '(\d+)%') { $matches[1] } else { [Math]::Round(((4 - $times.Count) / 4) * 100) }
    if ($times.Count -gt 0) {
        $avg = [Math]::Round(($times | Measure-Object -Average).Average)
        $min = ($times | Measure-Object -Minimum).Minimum
        $max = ($times | Measure-Object -Maximum).Maximum
        Write-Host "    Respostas: $($times.Count)/4 | perda: $loss% | mínimo: ${min}ms | média: ${avg}ms | máximo: ${max}ms"
    } else {
        Write-Color "    Sem resposta. Perda: $loss%." Yellow
    }
    Write-Log "$Description código $code perda $loss%" $(if ($code -eq 0) { 'OK' } else { 'WARN' })
    return ($code -eq 0)
}

function Get-State {
    if (Test-Path -LiteralPath $script:StateFile) {
        try { return (Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { }
    }
    return [pscustomobject]@{}
}

function Save-State {
    param([Parameter(Mandatory = $true)]$State)
    $State | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $script:StateFile -Encoding UTF8
}

function Set-StateValue {
    param([string]$Name, $Value)
    $state = Get-State
    if (@($state.PSObject.Properties | ForEach-Object { $_.Name }) -contains $Name) { $state.$Name = $Value }
    else { $state | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
    Save-State $state
}

function Get-StateValue {
    param([string]$Name)
    $state = Get-State
    if (@($state.PSObject.Properties | ForEach-Object { $_.Name }) -contains $Name) { return $state.$Name }
    return $null
}

function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Mask-Value {
    param([string]$Value, [int]$Visible = 4)
    if ([string]::IsNullOrWhiteSpace($Value)) { return 'não informado' }
    $clean = $Value.Trim()
    if ($clean.Length -le $Visible) { return ('*' * $clean.Length) }
    return ('********' + $clean.Substring($clean.Length - $Visible))
}


function Format-HealthStatus {
    param([string]$Status)
    switch ($Status) {
        'Healthy' { return 'Saudável' }
        'Warning' { return 'Atenção' }
        'Unhealthy' { return 'Com problema' }
        default { return $Status }
    }
}

function Test-Internet {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync('1.1.1.1', 443)
        if (-not $task.Wait(3000)) { return $false }
        return $client.Connected
    } catch {
        return $false
    } finally {
        $client.Dispose()
    }
}

function Test-Winget {
    return [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
}

function Assert-WingetAndInternet {
    if (-not (Test-Winget)) {
        Write-Color '  Winget não encontrado. Atualize o App Installer pela Microsoft Store.' Red
        Write-Log 'Winget não encontrado.' 'ERROR'
        return $false
    }
    if (-not (Test-Internet)) {
        Write-Color '  Sem conexão com a internet ou DNS/rede indisponível.' Red
        Write-Log 'Teste de internet falhou.' 'ERROR'
        return $false
    }
    return $true
}

function Install-WingetPackage {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Name
    )
    & winget.exe list --id $Id --exact --accept-source-agreements *> $null
    if ($LASTEXITCODE -eq 0) {
        Write-Color "  $Name já está instalado." Green
        Write-Log "$Name ($Id) já instalado." 'OK'
        return $true
    }
    return Invoke-Native -FilePath 'winget.exe' -Description "Instalando $Name" -Arguments @(
        'install', '--id', $Id, '--exact', '--silent',
        '--accept-package-agreements', '--accept-source-agreements'
    )
}

function Get-RamType {
    param($Module)
    switch ([int]$Module.SMBIOSMemoryType) {
        20 { return 'DDR' }
        21 { return 'DDR2' }
        22 { return 'DDR2 FB-DIMM' }
        24 { return 'DDR3' }
        26 { return 'DDR4' }
        34 { return 'DDR5' }
        default {
            $speed = [int]$Module.ConfiguredClockSpeed
            if ($speed -ge 4000) { return 'DDR5 (inferido)' }
            if ($speed -ge 2133) { return 'DDR4 (inferido)' }
            if ($speed -ge 1066) { return 'DDR3 (inferido)' }
            return 'tipo não identificado'
        }
    }
}

function Get-HardwareSnapshot {
    param([switch]$Force)
    if (-not $Force -and $null -ne $script:Snapshot) { return $script:Snapshot }

    $computer = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $os = Get-CimInstance Win32_OperatingSystem
    $currentVersion = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $modules = @(Get-CimInstance Win32_PhysicalMemory)
    $ramBytes = ($modules | Measure-Object Capacity -Sum).Sum
    $ramSpeed = ($modules | Measure-Object ConfiguredClockSpeed -Maximum).Maximum
    $ramType = if ($modules.Count -gt 0) { Get-RamType $modules[0] } else { 'não identificado' }
    $gpus = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name })
    $disks = @()
    try { $disks = @(Get-PhysicalDisk | Sort-Object DeviceId) } catch { }
    $volumes = @()
    try { $volumes = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' } | Sort-Object DriveLetter) } catch { }
    $battery = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
    $pendingReboot = $false
    foreach ($key in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )) {
        if (Test-Path $key) { $pendingReboot = $true }
    }

    $script:Snapshot = [pscustomobject]@{
        Computer = $computer
        Bios = $bios
        Cpu = $cpu
        Os = $os
        DisplayVersion = $currentVersion.DisplayVersion
        Build = ('{0}.{1}' -f $currentVersion.CurrentBuild, $currentVersion.UBR)
        Modules = $modules
        RamBytes = [double]$ramBytes
        RamSpeed = $ramSpeed
        RamType = $ramType
        Gpus = $gpus
        Disks = $disks
        Volumes = $volumes
        HasBattery = ($battery.Count -gt 0)
        Battery = $battery
        PendingReboot = $pendingReboot
    }
    $script:SnapshotAt = Get-Date
    return $script:Snapshot
}

function Show-Header {
    Clear-Host
    $width = 78
    $banner = @(
        '██████╗  ██████╗ ███╗   ███╗████████╗███████╗ ██████╗██╗  ██╗'
        '██╔══██╗██╔═══██╗████╗ ████║╚══██╔══╝██╔════╝██╔════╝██║  ██║'
        '██║  ██║██║   ██║██╔████╔██║   ██║   █████╗  ██║     ███████║'
        '██║  ██║██║   ██║██║╚██╔╝██║   ██║   ██╔══╝  ██║     ██╔══██║'
        '██████╔╝╚██████╔╝██║ ╚═╝ ██║   ██║   ███████╗╚██████╗██║  ██║'
        '╚═════╝  ╚═════╝ ╚═╝     ╚═╝   ╚═╝   ╚══════╝ ╚═════╝╚═╝  ╚═╝'
    )
    $inner = $width - 2
    Write-Color ('╔' + ('═' * $inner) + '╗') Cyan
    Write-Color ('║' + (' ' * $inner) + '║') Cyan
    foreach ($line in $banner) {
        $left = [Math]::Floor(($inner - $line.Length) / 2)
        $right = $inner - $line.Length - $left
        Write-Color ('║' + (' ' * $left) + $line + (' ' * $right) + '║') Cyan
    }
    Write-Color ('║' + (' ' * $inner) + '║') Cyan
    Write-Color ('╠' + ('═' * $inner) + '╣') Cyan
    $title = "CONSOLE OMNI v$script:Version  •  DIAGNÓSTICO  •  REPARO  •  PÓS-FORMATAÇÃO"
    $left = [Math]::Floor(($inner - $title.Length) / 2)
    $right = $inner - $title.Length - $left
    Write-Color ('║' + (' ' * $left) + $title + (' ' * $right) + '║') White
    $contact = "WhatsApp: $script:Phone  |  $script:Hours"
    $left = [Math]::Floor(($inner - $contact.Length) / 2)
    $right = $inner - $contact.Length - $left
    Write-Color ('║' + (' ' * $left) + $contact + (' ' * $right) + '║') Gray
    Write-Color ('╚' + ('═' * $inner) + '╝') Cyan
}

function Show-Summary {
    $s = Get-HardwareSnapshot
    $admin = if (Test-IsAdmin) { 'Administrador' } else { 'SEM administrador' }
    $winget = if (Test-Winget) { 'Winget OK' } else { 'Winget ausente' }
    Write-Host ''
    Write-Color ('  DIAGNÓSTICO RÁPIDO  •  atualizado às ' + $script:SnapshotAt.ToString('HH:mm:ss')) Yellow
    Write-Color "  Sistema : $($s.Os.Caption) $($s.DisplayVersion) (build $($s.Build))" White
    Write-Color "  Modelo  : $($s.Computer.Manufacturer) $($s.Computer.Model) | Serial: $(Mask-Value $s.Bios.SerialNumber)" White
    Write-Color "  CPU     : $($s.Cpu.Name.Trim()) | $($s.Cpu.NumberOfCores) núcleos / $($s.Cpu.NumberOfLogicalProcessors) threads" White
    Write-Color "  RAM     : $(Format-Bytes $s.RamBytes) $($s.RamType) $($s.RamSpeed) MHz | $($s.Modules.Count) módulo(s)" White
    foreach ($gpu in $s.Gpus) {
        Write-Color "  GPU     : $($gpu.Name) | driver $($gpu.DriverVersion)" White
    }
    foreach ($disk in $s.Disks) {
        Write-Color "  Disco $($disk.DeviceId) : $($disk.FriendlyName.Trim()) | $($disk.BusType)/$($disk.MediaType) | $(Format-Bytes $disk.Size) | $(Format-HealthStatus $disk.HealthStatus)" White
    }
    $reboot = if ($s.PendingReboot) { ' | REINICIALIZAÇÃO PENDENTE' } else { '' }
    Write-Color "  Estado  : $admin | $winget$reboot" $(if ($s.PendingReboot) { 'Yellow' } else { 'Gray' })
    Write-Color ('  ' + ('-' * 92)) DarkGray
}

function Show-Menu {
    Show-Header
    Show-Summary
    Write-Host ''
    Write-Color '  DIAGNÓSTICO E RELATÓRIOS' Yellow
    Write-Host '   [ 1] Gerar laudo técnico completo       [13] Saúde detalhada dos discos'
    Write-Host '   [ 2] Dispositivos com erro              [14] Relatório de bateria'
    Write-Host '   [ 3] Diagnóstico de rede                [15] Atualizações e reinicialização'
    Write-Host '   [ 4] Atualizar diagnóstico da tela      [16] Abrir logs da ferramenta'
    Write-Host ''
    Write-Color '  REPARO E MANUTENÇÃO' Yellow
    Write-Host '   [ 5] Reparo completo DISM + SFC         [17] Limpeza segura de temporários'
    Write-Host '   [ 6] Otimizar SSD/HDD detectado         [18] Limpeza de componentes WinSxS'
    Write-Host '   [ 7] Criar ponto de restauração         [19] Flush DNS e ARP'
    Write-Host '   [ 8] Desempenho máximo / restaurar      [20] Reset completo de rede'
    Write-Host ''
    Write-Color '  INSTALAÇÃO E PÓS-FORMATAÇÃO' Yellow
    Write-Host '   [ 9] Runtimes essenciais                [21] Limpar interface / desfazer'
    Write-Host '   [10] Aplicativos essenciais             [22] Chave OEM da BIOS'
    Write-Host '   [11] Instalar PowerShell 7              [23] TeamViewer para suporte'
    Write-Host '   [12] Ver e atualizar apps do Winget     [ 0] Sair'
    Write-Host ''
    Write-Color ('  ' + ('-' * 92)) DarkGray
}

function Get-DeviceErrorMeaning {
    param([int]$Code)
    switch ($Code) {
        1  { 'não configurado corretamente' }
        3  { 'driver pode estar corrompido ou memória insuficiente' }
        10 { 'dispositivo não pode iniciar' }
        12 { 'recursos insuficientes' }
        14 { 'precisa reiniciar' }
        18 { 'reinstalar drivers' }
        19 { 'registro de configuração incompleto/corrompido' }
        21 { 'Windows está removendo o dispositivo' }
        22 { 'dispositivo desativado' }
        24 { 'dispositivo ausente ou driver incorreto' }
        28 { 'driver não instalado' }
        29 { 'firmware não forneceu recursos necessários' }
        31 { 'Windows não carregou o driver' }
        32 { 'driver desativado' }
        37 { 'Windows não inicializou o driver' }
        39 { 'driver corrompido ou ausente' }
        43 { 'dispositivo relatou falha e foi interrompido' }
        45 { 'dispositivo não conectado atualmente' }
        default { 'consultar código no Gerenciador de Dispositivos' }
    }
}

function Invoke-DeviceCheck {
    Write-Section 'DISPOSITIVOS COM ERRO'
    $deviceErrors = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
    if ($deviceErrors.Count -eq 0) {
        Write-Color '  Nenhum dispositivo com erro encontrado.' Green
        Write-Log 'Nenhum dispositivo com erro.' 'OK'
        return
    }
    foreach ($device in $deviceErrors) {
        Write-Color "  [$($device.ConfigManagerErrorCode)] $($device.Name)" Yellow
        Write-Host "      $(Get-DeviceErrorMeaning $device.ConfigManagerErrorCode)"
        Write-Host "      $($device.DeviceID)" -ForegroundColor DarkGray
    }
    Write-Log ("{0} dispositivo(s) com erro." -f $deviceErrors.Count) 'WARN'
}


function Format-DateValue {
    param($Value, [switch]$DateOnly)
    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return 'não informado' }
    try { $date = [datetime]$Value; if ($DateOnly -or $date.TimeOfDay -eq [TimeSpan]::Zero) { return $date.ToString('dd/MM/yyyy') }; return $date.ToString('dd/MM/yyyy HH:mm:ss') } catch { return [string]$Value }
}

function Invoke-TechnicalReport {
    Write-Section 'LAUDO TÉCNICO DOMTECH'
    $s = Get-HardwareSnapshot -Force
    $includeSerial = Confirm-Action 'Incluir número de série completo no laudo?'
    $desktop = [Environment]::GetFolderPath('Desktop')
    $folder = Join-Path $desktop 'DomTech-Laudos'
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $file = Join-Path $folder "Laudo_Tecnico_DomTech_$stamp.txt"
    $serial = if ($includeSerial) { $s.Bios.SerialNumber } else { Mask-Value $s.Bios.SerialNumber }
    $lines = New-Object System.Collections.Generic.List[string]
    $add = { param($Text = '') $lines.Add([string]$Text) }

    & $add '================================================================================'
    & $add '                    DOMTECH - LAUDO TÉCNICO DE BANCADA'
    & $add '================================================================================'
    & $add "Data: $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss')"
    & $add "Ferramenta: $script:AppName $script:Version"
    & $add "Empresa: $script:Company | WhatsApp: $script:Phone"
    & $add ''
    & $add 'EQUIPAMENTO'
    & $add "Fabricante/modelo: $($s.Computer.Manufacturer) $($s.Computer.Model)"
    & $add "Serial: $serial"
    & $add "BIOS: $($s.Bios.SMBIOSBIOSVersion) | $(Format-DateValue $s.Bios.ReleaseDate -DateOnly)"
    & $add "Sistema: $($s.Os.Caption) $($s.DisplayVersion) | build $($s.Build) | $($s.Os.OSArchitecture)"
    & $add "Instalação do Windows: $(Format-DateValue $s.Os.InstallDate)"
    & $add "Última inicialização: $(Format-DateValue $s.Os.LastBootUpTime)"
    & $add "Reinicialização pendente: $(if ($s.PendingReboot) { 'Sim' } else { 'Não detectada' })"
    & $add ''
    & $add 'PROCESSADOR E MEMÓRIA'
    & $add "CPU: $($s.Cpu.Name.Trim())"
    & $add "Núcleos/threads: $($s.Cpu.NumberOfCores)/$($s.Cpu.NumberOfLogicalProcessors)"
    & $add "RAM total: $(Format-Bytes $s.RamBytes) $($s.RamType) $($s.RamSpeed) MHz"
    foreach ($module in $s.Modules) {
        $manufacturer = ([string]$module.Manufacturer).Trim()
        if ($manufacturer -match '^[0-9A-Fa-f]{4,}$') { $manufacturer = '' }
        $moduleName = (($manufacturer + ' ' + ([string]$module.PartNumber).Trim()).Trim())
        & $add "  - $($module.DeviceLocator): $(Format-Bytes $module.Capacity) | $moduleName | $($module.ConfiguredClockSpeed) MHz"
    }
    & $add ''
    & $add 'VÍDEO'
    foreach ($gpu in $s.Gpus) {
        & $add "  - $($gpu.Name) | driver $($gpu.DriverVersion) | $(Format-DateValue $gpu.DriverDate -DateOnly)"
    }
    & $add ''
    & $add 'ARMAZENAMENTO'
    foreach ($disk in $s.Disks) {
        & $add "  - Disco $($disk.DeviceId): $($disk.FriendlyName.Trim()) | $($disk.BusType)/$($disk.MediaType) | $(Format-Bytes $disk.Size) | saúde $(Format-HealthStatus $disk.HealthStatus) | firmware $($disk.FirmwareVersion)"
        try {
            $rel = $disk | Get-StorageReliabilityCounter -ErrorAction Stop
            $parts = @()
            if ($null -ne $rel.Temperature) { $parts += "Temperatura: $($rel.Temperature) °C" }
            if ($disk.MediaType -eq 'SSD' -and $null -ne $rel.Wear) { $parts += "desgaste: $($rel.Wear)%" }
            if ($null -ne $rel.ReadErrorsTotal) { $parts += "erros de leitura: $($rel.ReadErrorsTotal)" }
            if ($null -ne $rel.WriteErrorsTotal) { $parts += "erros de escrita: $($rel.WriteErrorsTotal)" }
            if ($null -ne $rel.PowerOnHours) { $parts += "horas ligado: $($rel.PowerOnHours)" }
            if ($parts.Count -gt 0) { & $add ('    ' + ($parts -join ' | ')) }
            else { & $add '    Contadores SMART/reliability não fornecidos pelo dispositivo.' }
        } catch {
            & $add '    Contadores SMART/reliability não fornecidos pelo dispositivo.'
        }
    }
    foreach ($volume in $s.Volumes) {
        & $add "  - Volume $($volume.DriveLetter): $(if ($volume.FileSystemLabel) { $volume.FileSystemLabel } else { 'sem rótulo' }) | $(Format-Bytes $volume.SizeRemaining) livres de $(Format-Bytes $volume.Size) | $($volume.FileSystem) | $(Format-HealthStatus $volume.HealthStatus)"
    }
    & $add ''
    & $add 'REDE'
    foreach ($adapter in @(Get-CimInstance Win32_NetworkAdapterConfiguration | Where-Object { $_.IPEnabled })) {
        & $add "  - $($adapter.Description)"
        $ipv4 = @($adapter.IPAddress | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' })
        if ($ipv4.Count -gt 0) { & $add "    IPv4: $($ipv4 -join ', ')" }
        $gateways = @($adapter.DefaultIPGateway | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' })
        if ($gateways.Count -gt 0) { & $add "    Gateway: $($gateways -join ', ')" }
        if ($adapter.DNSServerSearchOrder) { & $add "    DNS: $($adapter.DNSServerSearchOrder -join ', ')" }
    }
    & $add ''
    & $add 'DISPOSITIVOS COM ERRO'
    $deviceErrors = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
    if ($deviceErrors.Count -eq 0) { & $add '  Nenhum dispositivo com erro encontrado.' }
    foreach ($device in $deviceErrors) {
        & $add "  - [$($device.ConfigManagerErrorCode)] $($device.Name): $(Get-DeviceErrorMeaning $device.ConfigManagerErrorCode)"
    }
    & $add ''
    & $add 'OBSERVAÇÕES DE PRIVACIDADE'
    & $add 'A chave OEM do Windows não é incluída neste laudo.'
    & $add '================================================================================'

    $lines | Set-Content -LiteralPath $file -Encoding UTF8
    Write-Color "  Laudo salvo em: $file" Green
    Write-Log "Laudo gerado: $file (serial completo: $includeSerial)" 'OK'
    if (Confirm-Action 'Abrir o laudo agora?' -DefaultYes) {
        Start-Process notepad.exe -ArgumentList ('"{0}"' -f $file)
    }
}

function Invoke-BatteryReport {
    Write-Section 'RELATÓRIO DE BATERIA'
    $s = Get-HardwareSnapshot
    if (-not $s.HasBattery) {
        Write-Color '  Nenhuma bateria detectada. Este recurso é para notebooks/tablets.' Yellow
        return
    }
    $desktop = [Environment]::GetFolderPath('Desktop')
    $file = Join-Path $desktop ('Relatorio_Bateria_DomTech_{0}.html' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Write-Color '  > Gerando relatório de bateria' Cyan
    $batteryOutput = @(& powercfg.exe /batteryreport /output $file 2>&1 | ForEach-Object { [string]$_ })
    $batteryCode = $LASTEXITCODE
    if ($batteryCode -eq 0 -and (Test-Path -LiteralPath $file)) {
        Write-Color '  Relatório gerado.' Green
        try {
            $html = Get-Content -LiteralPath $file -Raw -Encoding UTF8
            $design = $null; $full = $null; $cycles = $null
            if ($html -match 'DESIGN CAPACITY(?:</span>)?</td>\s*<td>\s*([\d\.,]+)\s*mWh') { $design = [double](($matches[1] -replace '[^\d]','')) }
            if ($html -match 'FULL CHARGE CAPACITY(?:</span>)?</td>\s*<td>\s*([\d\.,]+)\s*mWh') { $full = [double](($matches[1] -replace '[^\d]','')) }
            if ($html -match 'CYCLE COUNT(?:</span>)?</td>\s*<td>\s*(\d+)') { $cycles = [int]$matches[1] }
            if ($design -gt 0 -and $full -gt 0) {
                $health = [Math]::Round(($full / $design) * 100, 1)
                $wear = [Math]::Round(100 - $health, 1)
                Write-Host "  Capacidade de projeto: $(([Math]::Round($design / 1000, 1)).ToString('0.0', [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR'))) Wh"
                Write-Host "  Carga completa atual: $(([Math]::Round($full / 1000, 1)).ToString('0.0', [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR'))) Wh"
                Write-Host "  Saúde estimada: $($health.ToString('0.0', [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR')))% | desgaste: $($wear.ToString('0.0', [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR')))%"
                if ($null -ne $cycles) { Write-Host "  Ciclos: $cycles" }
                if ($health -ge 80) { Write-Color '  Avaliação: bateria ainda utilizável; acompanhar desgaste.' Green }
                elseif ($health -ge 60) { Write-Color '  Avaliação: desgaste relevante; planejar troca conforme autonomia.' Yellow }
                else { Write-Color '  Avaliação: bateria degradada; troca recomendada.' Red }
            } else {
                Write-Color '  Não foi possível extrair o resumo de saúde do relatório.' Yellow
                Write-Log 'Resumo de bateria não extraído do HTML.' 'WARN'
            }
        } catch {
            Write-Color '  Não foi possível ler o resumo de saúde do relatório.' Yellow
            Write-Log "Falha ao ler resumo de bateria: $($_.Exception.Message)" 'WARN'
        }
        Write-Color "  Arquivo: $file" Green
        if (Confirm-Action 'Abrir o relatório agora?' -DefaultYes) { Start-Process $file }
    } else {
        Write-Color "  Falha ao gerar relatório de bateria (código $batteryCode)." Yellow
        Write-Log "powercfg batteryreport falhou ($batteryCode): $($batteryOutput -join ' | ')" 'WARN'
    }
}

function Invoke-StorageHealth {
    Write-Section 'SAÚDE DETALHADA DOS DISCOS'
    $s = Get-HardwareSnapshot -Force
    if ($s.Disks.Count -eq 0) {
        Write-Color '  Nenhum disco físico retornado pelo Windows.' Yellow
        return
    }
    foreach ($disk in $s.Disks) {
        Write-Color "  Disco $($disk.DeviceId): $($disk.FriendlyName.Trim())" Cyan
        Write-Host "    Tipo: $($disk.BusType)/$($disk.MediaType) | Capacidade: $(Format-Bytes $disk.Size) | Saúde: $(Format-HealthStatus $disk.HealthStatus)"
        Write-Host "    Firmware: $($disk.FirmwareVersion) | Serial: $(Mask-Value $disk.SerialNumber)"
        try {
            $rel = $disk | Get-StorageReliabilityCounter -ErrorAction Stop
            $parts = @()
            if ($null -ne $rel.Temperature) { $parts += "Temperatura: $($rel.Temperature) °C" }
            if ($null -ne $rel.TemperatureMax -and $rel.TemperatureMax -gt 0) { $parts += "máxima registrada: $($rel.TemperatureMax) °C" }
            if ($disk.MediaType -eq 'SSD' -and $null -ne $rel.Wear) { $parts += "desgaste: $($rel.Wear)%" }
            if ($null -ne $rel.PowerOnHours) { $parts += "horas ligado: $($rel.PowerOnHours)" }
            if ($null -ne $rel.StartStopCycleCount) { $parts += "ciclos: $($rel.StartStopCycleCount)" }
            if ($null -ne $rel.ReadErrorsTotal) { $parts += "erros de leitura: $($rel.ReadErrorsTotal)" }
            if ($null -ne $rel.WriteErrorsTotal) { $parts += "erros de escrita: $($rel.WriteErrorsTotal)" }
            if ($parts.Count -gt 0) { Write-Host ('    ' + ($parts -join ' | ')) }
            else { Write-Color '    Contadores SMART/reliability não fornecidos pelo dispositivo.' Yellow }
        } catch {
            Write-Color '    Contadores SMART/reliability não disponíveis para este dispositivo.' Yellow
        }
        Write-Host ''
    }
    foreach ($volume in $s.Volumes) {
        $freePercent = if ($volume.Size -gt 0) { [Math]::Round(($volume.SizeRemaining / $volume.Size) * 100, 1) } else { 0 }
        Write-Host "  Volume $($volume.DriveLetter): $(Format-Bytes $volume.SizeRemaining) livres ($($freePercent.ToString('0.0', [System.Globalization.CultureInfo]::GetCultureInfo('pt-BR')))%) de $(Format-Bytes $volume.Size) | $(Format-HealthStatus $volume.HealthStatus)"
    }
}

function Invoke-UpdateStatus {
    Write-Section 'ATUALIZAÇÕES E REINICIALIZAÇÃO'
    $s = Get-HardwareSnapshot -Force
    Write-Host "  Windows: $($s.Os.Caption) $($s.DisplayVersion), build $($s.Build)"
    Write-Host "  Reinicialização pendente: $(if ($s.PendingReboot) { 'SIM' } else { 'não detectada' })"
    Write-Host ''
    Write-Color '  Atualizações recentes:' Cyan
    $hotFixJob = Start-Job -ScriptBlock { Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 12 HotFixID, Description, InstalledOn }
    if (Wait-Job $hotFixJob -Timeout 15) {
        Receive-Job $hotFixJob | ForEach-Object {
            $kind = switch ($_.Description) { 'Security Update' { 'Segurança' } 'Update' { 'Atualização' } default { $_.Description } }
            Write-Host "    $($_.HotFixID) | $(Format-DateValue $_.InstalledOn) | $kind"
        }
    } else {
        Stop-Job $hotFixJob
        Write-Color '    Lista de atualizações recentes demorou demais e foi ignorada.' Yellow
        Write-Log 'Get-HotFix excedeu 15 segundos e foi ignorado.' 'WARN'
    }
    Remove-Job $hotFixJob -Force -ErrorAction SilentlyContinue
    Write-Host ''
    if (-not (Confirm-Action 'Procurar atualizações agora pelo Windows Update?' -DefaultYes)) { return }
    try {
        Write-Color '  Procurando atualizações... pode levar alguns minutos.' Cyan
        $session = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $result = $searcher.Search('IsInstalled=0 and IsHidden=0')
        $updates = @($result.Updates)
        if ($updates.Count -eq 0) {
            Write-Color '  Nenhuma atualização pendente encontrada.' Green
            return
        }
        Write-Color "  $($updates.Count) atualização(ões) disponível(is):" Yellow
        $collection = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($update in $updates) {
            Write-Host "    - $($update.Title)"
            if (-not $update.EulaAccepted) { $update.AcceptEula() }
            [void]$collection.Add($update)
        }
        if (-not (Confirm-Action 'Baixar e instalar essas atualizações agora?')) {
            if (Confirm-Action 'Abrir a tela do Windows Update?') { Start-Process 'ms-settings:windowsupdate' }
            return
        }
        $downloader = $session.CreateUpdateDownloader()
        $downloader.Updates = $collection
        Write-Color '  Baixando atualizações...' Cyan
        $downloadResult = $downloader.Download()
        $resultNames = @{ 0 = 'não iniciado'; 1 = 'em andamento'; 2 = 'concluído com sucesso'; 3 = 'concluído com erros'; 4 = 'falhou'; 5 = 'abortado' }
        Write-Host "  Download: $($resultNames[[int]$downloadResult.ResultCode])."
        if ([int]$downloadResult.ResultCode -notin @(2, 3)) { Write-Log "Download Windows Update código $($downloadResult.ResultCode)" 'WARN'; return }
        $installer = $session.CreateUpdateInstaller()
        $installer.Updates = $collection
        Write-Color '  Instalando atualizações...' Cyan
        $installResult = $installer.Install()
        $installCode = [int]$installResult.ResultCode
        if ($installCode -eq 2) { Write-Color '  Instalação concluída com sucesso.' Green }
        elseif ($installCode -eq 3) { Write-Color '  Instalação concluída com erros em parte das atualizações.' Yellow }
        else { Write-Color "  Instalação $($resultNames[$installCode])." Yellow }
        for ($i = 0; $i -lt $updates.Count; $i++) {
            try {
                $one = $installResult.GetUpdateResult($i)
                Write-Host "    - $($updates[$i].Title): $($resultNames[[int]$one.ResultCode])"
                Write-Log "Windows Update $($updates[$i].Title) código $($one.ResultCode) HResult $($one.HResult)" $(if ([int]$one.ResultCode -eq 2) { 'OK' } else { 'WARN' })
            } catch { }
        }
        if ($installResult.RebootRequired) {
            Write-Color '  Reinicialização necessária para concluir.' Yellow
            if (Confirm-Action 'Reiniciar agora?') { Restart-Computer -Force }
        }
    } catch {
        Write-Color "  Não consegui consultar o Windows Update: $($_.Exception.Message)" Yellow
        if (Confirm-Action 'Abrir a tela do Windows Update?') { Start-Process 'ms-settings:windowsupdate' }
    }
}

function Invoke-OpenLogs {
    Write-Section 'LOGS DO CONSOLE OMNI'
    Write-Host "  Log desta sessão: $script:LogFile"
    Write-Host ''
    Write-Color '  Últimas linhas desta sessão:' Cyan
    if (Test-Path -LiteralPath $script:LogFile) {
        Get-Content -LiteralPath $script:LogFile -Tail 20 -Encoding UTF8 | ForEach-Object { Write-Host "    $_" }
    }
    Write-Host ''
    if (Confirm-Action 'Abrir a pasta de logs com o arquivo atual selecionado?' -DefaultYes) {
        Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $script:LogFile)
    }
}

function Invoke-RestorePoint {
    Write-Section 'PONTO DE RESTAURAÇÃO'
    if (-not (Confirm-Action 'Criar um ponto de restauração agora?' -DefaultYes)) { return $false }
    try {
        Enable-ComputerRestore -Drive $env:SystemDrive -ErrorAction SilentlyContinue
        $description = "DomTech Console Omni {0}" -f (Get-Date -Format 'dd/MM/yyyy HH:mm')
        Checkpoint-Computer -Description $description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        $latest = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Sort-Object SequenceNumber -Descending | Select-Object -First 1
        if ($latest -and $latest.Description -eq $description) {
            Write-Color "  Ponto de restauração criado e verificado: $description" Green
        } elseif ($latest) {
            Write-Color "  Windows informou sucesso, mas o ponto mais recente é: $($latest.Description)" Yellow
        } else {
            Write-Color '  Windows informou sucesso, mas não consegui verificar o ponto criado.' Yellow
        }
        Write-Log "Ponto de restauração solicitado: $description" 'OK'
        return $true
    } catch {
        Write-Color "  Não foi possível criar: $($_.Exception.Message)" Yellow
        Write-Color '  O Windows pode limitar pontos muito frequentes ou a proteção pode estar desativada.' Gray
        Write-Log "Falha no ponto de restauração: $($_.Exception.Message)" 'WARN'
        return $false
    }
}

function Invoke-SfcClean {
    Write-Color '  > SFC /scannow' Cyan
    Write-Log 'Executando SFC /scannow' 'ACTION'
    $started = Get-Date
    $output = [System.Collections.Generic.List[string]]::new()
    $previousEncoding = [Console]::OutputEncoding
    try {
        try { [Console]::OutputEncoding = [System.Text.Encoding]::[System.Text.Encoding]::Unicode } catch { }
        & sfc.exe /scannow 2>&1 | ForEach-Object {
            $line = ([string]$_).Replace("`0", '')
            $output.Add($line)
            if ($line -match '(\d+)%') {
                Write-Host ("`r  Progresso: {0}% | {1}   " -f $matches[1], (Format-Duration ((Get-Date) - $started).TotalSeconds)) -NoNewline -ForegroundColor DarkCyan
            }
        }
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = 0 }
    } catch {
        $code = -1
        $output.Add($_.Exception.Message)
    } finally {
        try { [Console]::OutputEncoding = $previousEncoding } catch { }
    }
    Write-Host "`r                                  `r" -NoNewline
    $script:LastNativeCode = $code
    $elapsed = [Math]::Round(((Get-Date) - $started).TotalSeconds)
    $joined = $output -join "`n"
    $result = if ($joined -match 'did not find any integrity violations|não encontrou nenhuma viola..o de integridade|nao encontrou nenhuma violacao|nenhuma viola..o de integridade') { 'nenhuma violação de integridade encontrada' }
        elseif ($joined -match 'successfully repaired them|reparou os arquivos corrompidos|corrigiu os arquivos corrompidos|encontrou arquivos corrompidos e os reparou|arquivos corrompidos e os reparou') { 'arquivos corrompidos foram reparados' }
        elseif ($joined -match 'unable to fix some of them|não p.de corrigir alguns|nao pode corrigir alguns|não conseguiu corrigir alguns') { 'encontrou arquivos corrompidos, mas não conseguiu corrigir todos' }
        elseif ($joined -match 'could not perform the requested operation|não pôde executar a operação solicitada|nao pode executar') { 'não conseguiu executar a operação solicitada' }
        else { $null }
    if ($result) { Write-Host "    Resultado: $result."; Write-Log "SFC resultado: $result" 'OK' }
    else { Write-Log ("SFC saída sem resumo reconhecido: {0}" -f (($output | Where-Object { $_ -and $_ -notmatch '\d+%' }) -join ' | ')) 'WARN' }
    if ($code -eq 0) {
        Write-Color ("  Concluído em {0}." -f (Format-Duration $elapsed)) Green
        Write-Log "SFC concluído em $elapsed segundo(s)." 'OK'
        return $true
    }
    Write-Color "  SFC terminou com código $code. Detalhes no CBS.log." Yellow
    Write-Log ("SFC falhou ({0}): {1}" -f $code, ($output -join ' | ')) 'WARN'
    return $false
}

function Invoke-SystemRepair {
    Write-Section 'REPARO COMPLETO DO WINDOWS'
    Write-Host '  Ordem aplicada: DISM CheckHealth, ScanHealth, RestoreHealth e depois SFC.'
    Write-Host '  Isso pode demorar. Não desligue o equipamento durante o processo.'
    if (-not (Confirm-Action 'Iniciar o reparo completo?')) { return }
    $repairStarted = Get-Date
    [void](Invoke-DismClean @('/Online', '/Cleanup-Image', '/CheckHealth') 'DISM CheckHealth')
    [void](Invoke-DismClean @('/Online', '/Cleanup-Image', '/ScanHealth') 'DISM ScanHealth')
    $dismOk = Invoke-DismClean @('/Online', '/Cleanup-Image', '/RestoreHealth') 'DISM RestoreHealth'
    $sfcOk = Invoke-SfcClean
    Write-Host ''
    Write-Host '  Logs do Windows:'
    Write-Host '    C:\Windows\Logs\DISM\dism.log'
    Write-Host '    C:\Windows\Logs\CBS\CBS.log'
    if ($dismOk -and $sfcOk) { Write-Color ("  Reparo concluído. Tempo total: {0}." -f (Format-Duration ((Get-Date) - $repairStarted).TotalSeconds)) Green }
    else { Write-Color '  Um ou mais comandos retornaram erro. Analise os logs antes de repetir.' Yellow }
}

function Invoke-OptimizeVolumes {
    Write-Section 'OTIMIZAÇÃO DE SSD/HDD'
    $volumes = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' } | Sort-Object DriveLetter)
    $plan = @()
    foreach ($volume in $volumes) {
        $media = 'Desconhecido'
        try {
            $partition = Get-Partition -DriveLetter $volume.DriveLetter -ErrorAction Stop
            $disk = Get-Disk -Number $partition.DiskNumber -ErrorAction Stop
            $physical = Get-PhysicalDisk | Where-Object { $_.DeviceId -eq [string]$disk.Number } | Select-Object -First 1
            if ($physical) { $media = [string]$physical.MediaType }
        } catch { }
        $action = switch ($media) {
            'SSD' { 'ReTrim' }
            'HDD' { 'Desfragmentação' }
            default { 'Ignorar (tipo não confirmado)' }
        }
        $plan += [pscustomobject]@{ Letter = $volume.DriveLetter; Media = $media; Action = $action }
        Write-Host "  $($volume.DriveLetter): $media -> $action"
    }
    if (-not (Confirm-Action 'Executar somente as ações confirmadas acima?')) { return }
    foreach ($item in $plan) {
        $analysisOutput = $null; $defragOutput = $null
        try {
            if ($item.Action -eq 'ReTrim') {
                Write-Color "  ReTrim em $($item.Letter): executando..." Cyan
                $started = Get-Date
                Optimize-Volume -DriveLetter $item.Letter -ReTrim -ErrorAction Stop
                $seconds = [Math]::Round(((Get-Date) - $started).TotalSeconds, 1)
                Write-Color "  ReTrim em $($item.Letter): concluído em $seconds s." Green
                Write-Log "ReTrim concluído em $($item.Letter): em $seconds s" 'OK'
            } elseif ($item.Action -eq 'Desfragmentação') {
                Write-Color "  Analisando fragmentação de $($item.Letter):..." Cyan
                $fragmented = $null
                $prevEnc = [Console]::OutputEncoding; try { [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding(850) } catch { }; $analysisOutput = @(& defrag.exe "$($item.Letter):" /A /U 2>&1 | ForEach-Object { [string]$_ }); try { [Console]::OutputEncoding = $prevEnc } catch { }
                foreach ($line in $analysisOutput) {
                    if ($line -match '(?:fragmenta..o total|total fragmentation|total fragmented space|espa.o fragmentado total|total de espa.o fragmentado|fragmentado total)\s*=\s*(\d+)%') { $fragmented = [double]$matches[1] }
                }
                if ($null -ne $fragmented) { Write-Host "    Fragmentação detectada: $fragmented%" } else { Write-Log "Análise defrag $($item.Letter): $(($analysisOutput | Where-Object { $_ -match 'fragment|%|=' }) -join ' | ')" 'WARN' }
                if ($null -ne $fragmented -and $fragmented -le 1) {
                    Write-Color "  $($item.Letter): já está otimizado; desfragmentação ignorada." Green
                    Write-Log "Desfragmentação ignorada em $($item.Letter): fragmentação $fragmented%" 'OK'
                    continue
                }
                Write-Color "  Desfragmentando $($item.Letter): executando..." Cyan
                $started = Get-Date
                $prevEnc = [Console]::OutputEncoding; try { [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding(850) } catch { }; $defragOutput = @(& defrag.exe "$($item.Letter):" /D /U 2>&1 | ForEach-Object { [string]$_ }); try { [Console]::OutputEncoding = $prevEnc } catch { }
                if ($LASTEXITCODE -ne 0) { throw "defrag.exe retornou código $LASTEXITCODE. Detalhes no log." }
                $seconds = [Math]::Round(((Get-Date) - $started).TotalSeconds, 1)
                Write-Color "  Desfragmentação de $($item.Letter): concluída em $seconds s." Green
                Write-Log "Desfragmentação concluída em $($item.Letter): em $seconds s" 'OK'
            }
        } catch {
            Write-Color "  Falha em $($item.Letter): $($_.Exception.Message)" Yellow
            Write-Log "Falha ao otimizar $($item.Letter): $($_.Exception.Message)" 'WARN'
            if ($analysisOutput) { Write-Log "Análise defrag $($item.Letter): $(($analysisOutput | Where-Object { $_ -match 'fragment|%|=' }) -join ' | ')" 'WARN' }
            if ($defragOutput) { Write-Log "Defrag $($item.Letter): $($defragOutput -join ' | ')" 'WARN' }
        }
    }
}

function Get-PowerSchemes {
    $output = & powercfg.exe /list
    $schemes = @()
    foreach ($line in $output) {
        if ($line -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s+\((.+?)\)\s*(\*)?') {
            $schemes += [pscustomobject]@{
                Guid = $matches[1].ToLowerInvariant()
                Name = $matches[2]
                Active = ($matches[3] -eq '*')
            }
        }
    }
    return $schemes
}

function Invoke-PowerMenu {
    Write-Section 'DESEMPENHO MÁXIMO'
    $schemes = @(Get-PowerSchemes)
    foreach ($scheme in $schemes) {
        $mark = if ($scheme.Active) { ' [ATIVO]' } else { '' }
        $kind = switch ($scheme.Guid) {
            '381b4222-f694-41f0-9685-ff5bb260df2e' { 'padrão do Windows' }
            '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' { 'padrão do Windows' }
            'a1841308-3541-4fab-bc81-f71556f20b4a' { 'padrão do Windows' }
            default { 'personalizado' }
        }
        Write-Host "  $($scheme.Name) ($kind)$mark"
    }
    Write-Host ''
    Write-Host '  [1] Ativar Desempenho Máximo'
    Write-Host '  [2] Restaurar plano anterior salvo pela DomTech'
    Write-Host '  [3] Ativar Equilibrado'
    Write-Host '  [0] Voltar'
    $choice = Read-Host '  Escolha'
    $active = $schemes | Where-Object Active | Select-Object -First 1

    if ($choice -eq '1') {
        if ($active) { Set-StateValue 'PreviousPowerScheme' $active.Guid }
        $ultimate = $schemes | Where-Object { $_.Name -match 'Desempenho M.ximo|Ultimate Performance' } | Select-Object -First 1
        if (-not $ultimate) {
            $output = & powercfg.exe -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61
            $guid = $null
            if (($output -join ' ') -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
                $guid = $matches[1]
            }
            if (-not $guid) {
                Write-Color '  Não foi possível criar o plano Desempenho Máximo neste equipamento.' Yellow
                return
            }
            $ultimate = [pscustomobject]@{ Guid = $guid; Name = 'Desempenho Máximo' }
        }
        [void](Invoke-Native 'powercfg.exe' @('/setactive', $ultimate.Guid) 'Ativando Desempenho Máximo')
        Set-StateValue 'UltimatePowerScheme' $ultimate.Guid
    } elseif ($choice -eq '2') {
        $previous = Get-StateValue 'PreviousPowerScheme'
        if (-not $previous) {
            Write-Color '  Nenhum plano anterior foi salvo ainda.' Yellow
            return
        }
        [void](Invoke-Native 'powercfg.exe' @('/setactive', [string]$previous) 'Restaurando plano anterior')
    } elseif ($choice -eq '3') {
        if ($active) { Set-StateValue 'PreviousPowerScheme' $active.Guid }
        [void](Invoke-Native 'powercfg.exe' @('/setactive', '381b4222-f694-41f0-9685-ff5bb260df2e') 'Ativando plano Equilibrado')
    }
}

function Get-FolderSize {
    param([string]$Path, [string]$Filter = '*')
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    try {
        $sum = (Get-ChildItem -LiteralPath $Path -Filter $Filter -Recurse -Force -File -ErrorAction SilentlyContinue |
            Measure-Object Length -Sum).Sum
        if ($null -eq $sum) { return 0 }
        return [double]$sum
    } catch { return 0 }
}

function Invoke-SafeCleanup {
    Write-Section 'LIMPEZA SEGURA DE TEMPORÁRIOS'
    Write-Host '  Serão removidos apenas arquivos temporários com mais de 24 horas.'
    Write-Host '  Prefetch NÃO será apagado. A Lixeira só será esvaziada se você confirmar separadamente.'
    $targets = @(
        [pscustomobject]@{ Name = 'Temp do usuário'; Path = $env:TEMP },
        [pscustomobject]@{ Name = 'Temp do Windows'; Path = (Join-Path $env:SystemRoot 'Temp') },
        [pscustomobject]@{ Name = 'Cache de miniaturas'; Path = (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer') }
    )
    $before = 0
    foreach ($target in $targets) {
        $size = Get-FolderSize $target.Path $(if ($target.Name -eq 'Cache de miniaturas') { 'thumbcache_*.db' } else { '*' })
        $before += $size
        Write-Host "  $($target.Name): $(Format-Bytes $size) | $($target.Path)"
    }
    if (-not (Confirm-Action 'Limpar os temporários antigos listados?')) { return }

    $limit = (Get-Date).AddHours(-24)
    $removed = 0
    $cleanupErrors = 0
    foreach ($target in $targets) {
        if (-not (Test-Path -LiteralPath $target.Path)) { continue }
        $filter = if ($target.Name -eq 'Cache de miniaturas') { 'thumbcache_*.db' } else { '*' }
        Get-ChildItem -LiteralPath $target.Path -Filter $filter -Recurse -Force -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $limit } |
            ForEach-Object {
                try {
                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop
                    $removed++
                } catch { $cleanupErrors++ }
            }
    }
    $after = 0
    foreach ($target in $targets) { $after += Get-FolderSize $target.Path $(if ($target.Name -eq 'Cache de miniaturas') { 'thumbcache_*.db' } else { '*' }) }
    $freed = [Math]::Max(0, $before - $after)
    Write-Color "  Arquivos removidos: $removed | em uso/protegidos: $cleanupErrors | espaço liberado aprox.: $(Format-Bytes $freed)" Green
    Write-Log "Limpeza segura: $removed removidos, $cleanupErrors erros, $(Format-Bytes $freed) liberados." 'OK'

    if (Confirm-Action 'Esvaziar a Lixeira agora? Isso é irreversível.') {
        try {
            Clear-RecycleBin -Force -ErrorAction Stop
            Write-Color '  Lixeira esvaziada.' Green
            Write-Log 'Lixeira esvaziada por confirmação do usuário.' 'ACTION'
        } catch {
            Write-Color "  Não foi possível esvaziar: $($_.Exception.Message)" Yellow
        }
    }
}

function Invoke-WinSxSCleanup {
    Write-Section 'LIMPEZA DE COMPONENTES WinSxS'
    Write-Host '  [1] Analisar espaço recuperável'
    Write-Host '  [2] Limpeza normal (recomendada)'
    Write-Host '  [3] Limpeza avançada com /ResetBase (impede desinstalar atualizações anteriores)'
    Write-Host '  [0] Voltar'
    $choice = Read-Host '  Escolha'
    if ($choice -eq '1') {
        [void](Invoke-DismClean @('/Online', '/Cleanup-Image', '/AnalyzeComponentStore') 'Analisando WinSxS' -Analyze)
    } elseif ($choice -eq '2') {
        if (Confirm-Action 'Executar a limpeza normal do WinSxS?') {
            [void](Invoke-DismClean @('/Online', '/Cleanup-Image', '/StartComponentCleanup') 'Limpando WinSxS')
        }
    } elseif ($choice -eq '3') {
        if (Confirm-Typed 'RESETBASE' 'Você não conseguirá desinstalar atualizações já incorporadas ao Windows.') {
            [void](Invoke-DismClean @('/Online', '/Cleanup-Image', '/StartComponentCleanup', '/ResetBase') 'WinSxS com ResetBase')
        }
    }
}

function Invoke-Runtimes {
    Write-Section 'RUNTIMES ESSENCIAIS'
    if (-not (Assert-WingetAndInternet)) { return }
    $packages = @(
        @{ Id = 'Microsoft.VCRedist.2015+.x64'; Name = 'Visual C++ 2015-2022 x64' },
        @{ Id = 'Microsoft.VCRedist.2015+.x86'; Name = 'Visual C++ 2015-2022 x86' },
        @{ Id = 'Microsoft.DirectX'; Name = 'DirectX End-User Runtime' },
        @{ Id = 'Microsoft.DotNet.DesktopRuntime.8'; Name = '.NET Desktop Runtime 8' }
    )
    foreach ($package in $packages) { Write-Host "  - $($package.Name)" }
    if (-not (Confirm-Action 'Instalar/verificar esses runtimes?' -DefaultYes)) { return }
    foreach ($package in $packages) {
        [void](Install-WingetPackage -Id $package.Id -Name $package.Name)
    }
}

function Invoke-EssentialApps {
    Write-Section 'APLICATIVOS ESSENCIAIS'
    if (-not (Assert-WingetAndInternet)) { return }
    $apps = @(
        @{ Key = '1'; Id = 'Brave.Brave'; Name = 'Brave' },
        @{ Key = '2'; Id = 'Google.Chrome'; Name = 'Google Chrome' },
        @{ Key = '3'; Id = '7zip.7zip'; Name = '7-Zip' },
        @{ Key = '4'; Id = 'Adobe.Acrobat.Reader.64-bit'; Name = 'Adobe Acrobat Reader' },
        @{ Key = '5'; Id = 'VideoLAN.VLC'; Name = 'VLC' },
        @{ Key = '6'; Id = 'RARLab.WinRAR'; Name = 'WinRAR' }
    )
    foreach ($app in $apps) { Write-Host "  [$($app.Key)] $($app.Name)" }
    Write-Host '  [T] Todos os aplicativos acima'
    Write-Host '  [0] Voltar'
    $selection = Read-Host '  Escolha (ex.: 1,3,5 ou T)'
    if ($selection.Trim() -eq '0') { return }
    $selected = @()
    if ($selection.Trim() -match '^(?i)t$') {
        $selected = $apps
    } else {
        $tokens = @($selection -split '[,;\s]+' | Where-Object { $_ })
        foreach ($token in $tokens) {
            $found = $apps | Where-Object { $_.Key -eq $token }
            if ($found) { $selected += $found }
            else { Write-Color "  Opção ignorada: $token" Yellow }
        }
    }
    if ($selected.Count -eq 0) {
        Write-Color '  Nenhum aplicativo válido selecionado.' Yellow
        return
    }
    Write-Host ''
    Write-Color '  Serão instalados/verificados:' Cyan
    foreach ($app in $selected) { Write-Host "    - $($app.Name)" }
    if (-not (Confirm-Action 'Continuar?' -DefaultYes)) { return }
    foreach ($app in $selected) {
        [void](Install-WingetPackage -Id $app.Id -Name $app.Name)
    }
}

function Invoke-PowerShell7 {
    Write-Section 'POWERSHELL 7'
    if (-not (Assert-WingetAndInternet)) { return }
    if (Confirm-Action 'Instalar/verificar o PowerShell 7?' -DefaultYes) {
        [void](Install-WingetPackage -Id 'Microsoft.PowerShell' -Name 'PowerShell 7')
    }
}


function Invoke-WingetAsUser {
    param([Parameter(Mandatory = $true)][string]$Id)

    Write-Color '  Pacote instalado no escopo do usuário. Repetindo sem elevação...' Yellow
    $taskName = 'DomTech-Winget-' + [guid]::NewGuid().ToString('N')
    $logFile = Join-Path $script:LogDir ($taskName + '.log')
    $command = "chcp.com 65001 | Out-Null; [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(); & winget.exe upgrade --id '$Id' --exact --accept-package-agreements --accept-source-agreements *> '$logFile'; exit `$LASTEXITCODE"
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -Command `"$command`""
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

    try {
        Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null
        Start-ScheduledTask -TaskName $taskName
        do {
            Start-Sleep -Seconds 2
            $task = Get-ScheduledTask -TaskName $taskName
        } while ($task.State -eq 'Running')

        $result = (Get-ScheduledTaskInfo -TaskName $taskName).LastTaskResult
        if (Test-Path -LiteralPath $logFile) {
            Get-Content -LiteralPath $logFile -Encoding Unicode -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }
        }
        Write-Log "Winget sem elevação para $Id terminou com código $result." $(if ($result -eq 0) { 'OK' } else { 'WARN' })
        return ($result -eq 0)
    } catch {
        Write-Color "  Não foi possível repetir sem elevação: $($_.Exception.Message)" Red
        Write-Log "Falha ao repetir Winget sem elevação para $Id : $($_.Exception.Message)" 'ERROR'
        return $false
    } finally {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    }
}


function Get-WingetUpgradeIds {
    param([object[]]$Output)
    $ids = @()
    $seen = @{}
    $afterSeparator = $false
    foreach ($line in $Output) {
        $text = [string]$line
        if ($text -match '^-{5,}') { $afterSeparator = $true; continue }
        if (-not $afterSeparator) { continue }
        if ($text -match '\s([A-Za-z0-9][A-Za-z0-9._-]*\.[A-Za-z0-9][A-Za-z0-9._-]*)\s') {
            $id = $matches[1]
            if (-not $seen.ContainsKey($id)) {
                $seen[$id] = $true
                $ids += $id
            }
        }
    }
    return $ids
}

function Invoke-WingetUpgrade {
    Write-Section 'ATUALIZAÇÕES DE APLICATIVOS (WINGET)'
    if (-not (Assert-WingetAndInternet)) { return }
    Write-Color '  Consultando atualizações disponíveis...' Cyan
    $output = @(& winget.exe upgrade --accept-source-agreements 2>&1)
    $code = $LASTEXITCODE
    $output | ForEach-Object { Write-Host $_ }
    Write-Log "Consulta winget upgrade terminou com código $code." 'INFO'
    $ids = @(Get-WingetUpgradeIds -Output $output)
    if ($ids.Count -eq 0) {
        Write-Color '  Nenhuma atualização identificada para instalar.' Green
        return
    }

    Write-Host ''
    Write-Host '  Atualizar pode fechar aplicativos, exigir reinicialização ou alterar versões usadas pelo cliente.'
    Write-Host '  A atualização será feita um aplicativo por vez, com resultado individual.'
    if (-not (Confirm-Action 'Atualizar todos os aplicativos listados?')) { return }

    $success = @()
    $failed = @()
    $index = 0
    foreach ($id in $ids) {
        $index++
        Write-Host ''
        Write-Color "  [$index/$($ids.Count)] $id" Cyan
        $ok = Invoke-Native 'winget.exe' @(
            'upgrade', '--id', $id, '--exact',
            '--accept-package-agreements', '--accept-source-agreements'
        ) "Atualizando $id"
        if (-not $ok -and $script:LastNativeCode -eq -1978335107) { $ok = Invoke-WingetAsUser -Id $id }
        if ($ok) { $success += $id } else { $failed += $id }
    }

    $pending = @()
    if ($success.Count -gt 0) {
        Write-Color '  Conferindo se as versões realmente mudaram...' Cyan
        $checkOutput = @(& winget.exe upgrade --accept-source-agreements 2>&1)
        $stillListed = @(Get-WingetUpgradeIds -Output $checkOutput)
        $pending = @($success | Where-Object { $stillListed -contains $_ })
    }
    $confirmed = @($success | Where-Object { $pending -notcontains $_ })

    Write-Host ''
    Write-Color "  Resumo Winget: $($confirmed.Count) confirmado(s), $($pending.Count) pendente(s) de reinício/verificação, $($failed.Count) com falha." $(if ($failed.Count -eq 0 -and $pending.Count -eq 0) { 'Green' } else { 'Yellow' })
    foreach ($id in $pending) { Write-Color "    Pendente: $id — feche e reabra o aplicativo, depois consulte novamente." Yellow }
    foreach ($id in $failed) { Write-Color "    Falhou: $id" Yellow }
    Write-Log "Resumo Winget: $($confirmed.Count) confirmado(s); pendentes: $($pending -join ', '); falhas: $($failed -join ', ')" $(if ($failed.Count -eq 0 -and $pending.Count -eq 0) { 'OK' } else { 'WARN' })
}

function Get-RegistryValueState {
    param([string]$Path, [string]$Name)
    if (-not (Test-Path $Path)) { return [pscustomobject]@{ Path = $Path; Name = $Name; Exists = $false; Value = $null } }
    $item = Get-ItemProperty -Path $Path -ErrorAction SilentlyContinue
    if ($null -ne $item -and (@($item.PSObject.Properties | ForEach-Object { $_.Name }) -contains $Name)) {
        return [pscustomobject]@{ Path = $Path; Name = $Name; Exists = $true; Value = $item.$Name }
    }
    return [pscustomobject]@{ Path = $Path; Name = $Name; Exists = $false; Value = $null }
}

function Set-RegistryDword {
    param([string]$Path, [string]$Name, [int]$Value)
    try {
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType DWord -Force -ErrorAction Stop | Out-Null
        return $true
    } catch {
        Write-Log "Falha ao gravar registro $Path\$Name : $($_.Exception.Message)" 'WARN'
        return $false
    }
}

function Restart-Explorer {
    Write-Color '  Reiniciando o Explorer...' Cyan
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) {
        Start-Process explorer.exe
    }
}

function Invoke-InterfaceMenu {
    Write-Section 'INTERFACE DO WINDOWS'
    Write-Host '  [1] Ocultar Widgets/Notícias e ícone Spotlight'
    Write-Host '  [2] Desfazer usando o backup salvo pela DomTech'
    Write-Host '  [0] Voltar'
    $choice = Read-Host '  Escolha'
    $settings = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'; Name = '{2cc81263-c632-43c6-94e4-5082b207b5a0}'; Value = 1 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\ClassicStartMenu'; Name = '{2cc81263-c632-43c6-94e4-5082b207b5a0}'; Value = 1 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Feeds'; Name = 'ShellFeedsTaskbarViewMode'; Value = 2 },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarDa'; Value = 0 }
    )
    if ($choice -eq '1') {
        if (-not (Get-StateValue 'InterfaceBackup')) {
            $backup = @($settings | ForEach-Object { Get-RegistryValueState $_.Path $_.Name })
            Set-StateValue 'InterfaceBackup' $backup
        }
        $failed = @()
        foreach ($setting in $settings) {
            if (-not (Set-RegistryDword $setting.Path $setting.Name $setting.Value)) { $failed += $setting.Name }
        }
        if ($failed.Count -gt 0) {
            $policyOk = Set-RegistryDword 'HKLM:\Software\Policies\Microsoft\Windows\Windows Feeds' 'EnableFeeds' 0
            if ($policyOk) { Write-Color '  Widgets desativados pela política do Windows.' Cyan } else { Write-Color '  A política de Widgets também foi protegida pelo Windows.' Yellow }
        }
        Write-Log "Interface ajustada; falhas de registro: $($failed -join ', ')" 'ACTION'
        Restart-Explorer
        if ($failed.Count -eq 0) {
            Write-Color '  Interface ajustada. A opção 2 desfaz usando o backup.' Green
        } else {
            Write-Color '  Interface ajustada parcialmente; o Windows protegeu alguns valores do usuário.' Yellow
        }
    } elseif ($choice -eq '2') {
        $backup = Get-StateValue 'InterfaceBackup'
        if (-not $backup) {
            Write-Color '  Nenhum backup de interface encontrado.' Yellow
            return
        }
        foreach ($entry in @($backup)) {
            if ($entry.Exists) {
                [void](Set-RegistryDword $entry.Path $entry.Name ([int]$entry.Value))
            } else {
                Remove-ItemProperty -Path $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue
            }
        }
        Remove-ItemProperty -Path 'HKLM:\Software\Policies\Microsoft\Windows\Windows Feeds' -Name 'EnableFeeds' -ErrorAction SilentlyContinue
        Restart-Explorer
        Write-Color '  Interface restaurada.' Green
        Write-Log 'Interface restaurada pelo backup DomTech.' 'OK'
    }
}

function Invoke-OemKey {
    Write-Section 'CHAVE OEM DA BIOS'
    $key = (Get-CimInstance SoftwareLicensingService).OA3xOriginalProductKey
    if ([string]::IsNullOrWhiteSpace($key)) {
        Write-Color '  Nenhuma chave OEM encontrada no firmware.' Yellow
        return
    }
    Write-Host "  Chave detectada: $(Mask-Value $key 5)"
    Write-Host '  Não compartilhe essa chave em fotos, laudos ou mensagens sem necessidade.'
    if (Confirm-Action 'Copiar a chave completa para a área de transferência sem mostrar na tela?') {
        try { Set-Clipboard -Value $key; Write-Color '  Chave copiada. Cole somente no local necessário.' Green } catch { Write-Color '  Não consegui copiar a chave.' Yellow }
        Write-Log 'Chave OEM copiada a pedido do técnico, sem exibição completa (valor não registrado).' 'ACTION'
    } elseif (Confirm-Action 'Revelar a chave completa nesta tela? Evite captura de tela.') {
        Write-Color "  $key" Green
        Write-Log 'Chave OEM revelada localmente a pedido do técnico (valor não registrado).' 'ACTION'
    }
}

function Invoke-TeamViewer {
    Write-Section 'TEAMVIEWER PARA SUPORTE'
    if (-not (Assert-WingetAndInternet)) { return }
    Write-Host '  Instale apenas com ciência e consentimento do cliente.'
    Write-Host '  Depois do atendimento, confirme se ele deseja manter ou remover o acesso remoto.'
    if (Confirm-Action 'Instalar/verificar o TeamViewer?') {
        [void](Install-WingetPackage -Id 'TeamViewer.TeamViewer' -Name 'TeamViewer')
    }
}

function Invoke-NetworkDiagnostics {
    Write-Section 'DIAGNÓSTICO DE REDE'
    $adapters = @(Get-CimInstance Win32_NetworkAdapterConfiguration | Where-Object { $_.IPEnabled })
    if ($adapters.Count -eq 0) {
        Write-Color '  Nenhum adaptador com IP habilitado.' Yellow
    }
    foreach ($adapter in $adapters) {
        Write-Color "  $($adapter.Description)" Cyan
        $ipv4 = @($adapter.IPAddress | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' })
        $gateways = @($adapter.DefaultIPGateway | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' })
        if ($ipv4.Count -gt 0) { Write-Host "    IPv4: $($ipv4 -join ', ')" }
        if ($gateways.Count -gt 0) { Write-Host "    Gateway: $($gateways -join ', ')" }
        if ($adapter.DNSServerSearchOrder) { Write-Host "    DNS: $($adapter.DNSServerSearchOrder -join ', ')" }
        Write-Host "    DHCP: $(if ($adapter.DHCPEnabled) { 'Sim' } else { 'Não' })"
    }
    Write-Host ''
    $gateway = $adapters | ForEach-Object { $_.DefaultIPGateway } | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' } | Select-Object -First 1
    if ($gateway) {
        [void](Invoke-PingClean ([string]$gateway) "Ping no gateway $gateway")
    }
    [void](Invoke-PingClean '1.1.1.1' 'Ping externo 1.1.1.1')
    try {
        $dns = @(Resolve-DnsName 'www.microsoft.com' -Type A -ErrorAction Stop | Where-Object { $_.PSObject.Properties['IPAddress'] } | Select-Object -First 3)
        if ($dns.Count -eq 0) { throw 'Nenhum endereço IPv4 retornado.' }
        Write-Color '  Resolução DNS funcionando:' Green
        $dns | ForEach-Object { Write-Host "    $($_.Name) -> $($_.IPAddress)" }
    } catch {
        Write-Color "  Falha de DNS: $($_.Exception.Message)" Yellow
    }
}

function Invoke-FlushNetworkCache {
    Write-Section 'FLUSH DNS E ARP'
    [void](Invoke-Native 'ipconfig.exe' @('/flushdns') 'Limpando cache DNS' -Quiet)
    [void](Invoke-Native 'arp.exe' @('-d', '*') 'Limpando cache ARP' -Quiet)
    [void](Invoke-Native 'nbtstat.exe' @('-R') 'Recarregando cache NetBIOS' -Quiet)
}

function Invoke-NetworkReset {
    Write-Section 'RESET COMPLETO DE REDE'
    Write-Host '  Isso redefine Winsock e TCP/IP. Pode exigir reinicialização e afetar VPN, proxy,'
    Write-Host '  IP estático, mapeamentos e softwares de segurança/rede.'
    if (-not (Confirm-Typed 'REDE' 'Use somente quando o diagnóstico indicar pilha de rede corrompida.')) { return }
    [void](Invoke-RestorePoint)
    $ok1 = Invoke-Native 'netsh.exe' @('winsock', 'reset') 'Reset Winsock'
    $ok2 = Invoke-Native 'netsh.exe' @('int', 'ip', 'reset') 'Reset TCP/IP'
    if ($ok1 -and $ok2) {
        Write-Color '  Reinicie o computador para concluir.' Yellow
        if (Confirm-Action 'Reiniciar agora?') {
            Restart-Computer -Force
        }
    }
}

function Invoke-Main {
    Write-Log "$script:AppName $script:Version iniciado. Admin=$(Test-IsAdmin)" 'INFO'
    if (-not (Test-IsAdmin)) {
        Write-Color 'Este console precisa ser executado como administrador.' Red
        Write-Color 'Feche e abra novamente pelo executável DomTech.' Yellow
        Pause-Menu
        return
    }

    if ($DiagnosticoRapido) {
        Show-Header
        Show-Summary
        return
    }

    while ($true) {
        Show-Menu
        $choice = (Read-Host '  Escolha uma opção').Trim()
        try {
            switch ($choice) {
                '1'  { Invoke-TechnicalReport }
                '2'  { Invoke-DeviceCheck }
                '3'  { Invoke-NetworkDiagnostics }
                '4'  { [void](Get-HardwareSnapshot -Force); Write-Color '  Diagnóstico atualizado.' Green }
                '5'  { Invoke-SystemRepair }
                '6'  { Invoke-OptimizeVolumes }
                '7'  { [void](Invoke-RestorePoint) }
                '8'  { Invoke-PowerMenu }
                '9'  { Invoke-Runtimes }
                '10' { Invoke-EssentialApps }
                '11' { Invoke-PowerShell7 }
                '12' { Invoke-WingetUpgrade }
                '13' { Invoke-StorageHealth }
                '14' { Invoke-BatteryReport }
                '15' { Invoke-UpdateStatus }
                '16' { Invoke-OpenLogs }
                '17' { Invoke-SafeCleanup }
                '18' { Invoke-WinSxSCleanup }
                '19' { Invoke-FlushNetworkCache }
                '20' { Invoke-NetworkReset }
                '21' { Invoke-InterfaceMenu }
                '22' { Invoke-OemKey }
                '23' { Invoke-TeamViewer }
                '0'  {
                    Write-Log 'Console encerrado pelo usuário.' 'INFO'
                    Write-Color '  DomTech agradece. Até a próxima bancada.' Cyan
                    return
                }
                default { Write-Color '  Opção inválida.' Yellow }
            }
        } catch {
            Write-Color "  Erro inesperado: $($_.Exception.Message)" Red
            Write-Log "Erro inesperado na opção $choice : $($_.Exception.ToString())" 'ERROR'
        }
        if ($choice -ne '4') { Pause-Menu }
    }
}

Invoke-Main
