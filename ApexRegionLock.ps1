param(
    [ValidateSet("install", "remove", "status", "list")]
    [string]$Mode = "install",

    [string[]]$KeepRegions,

    [string]$ApexPath,

    [ValidateSet("aws")]
    [string]$Provider = "aws",

    [int]$BatchSize = 120,

    [switch]$IncludeNonEc2
)

$ErrorActionPreference = "Stop"
$RulePrefix = "ApexRegionLock"
$AwsIpRangesUrl = "https://ip-ranges.amazonaws.com/ip-ranges.json"

$RegionCatalog = [ordered]@{
    "1"  = @{ Code = "ap-northeast-1"; Name = "Tokyo / 东京"; Hint = "Apex 常见东京数据中心" }
    "2"  = @{ Code = "ap-east-1";      Name = "Hong Kong / 香港"; Hint = "Apex 常见香港数据中心" }
    "3"  = @{ Code = "ap-southeast-1"; Name = "Singapore / 新加坡"; Hint = "Apex 常见新加坡数据中心" }
    "4"  = @{ Code = "ap-northeast-2"; Name = "Seoul / 首尔"; Hint = "韩国" }
    "5"  = @{ Code = "ap-southeast-2"; Name = "Sydney / 悉尼"; Hint = "澳洲" }
    "6"  = @{ Code = "us-west-1";      Name = "US West N. California / 美西"; Hint = "美国西部" }
    "7"  = @{ Code = "us-west-2";      Name = "US West Oregon / 美西俄勒冈"; Hint = "美国西部" }
    "8"  = @{ Code = "us-east-1";      Name = "US East Virginia / 美东弗吉尼亚"; Hint = "美国东部" }
    "9"  = @{ Code = "eu-central-1";   Name = "Frankfurt / 法兰克福"; Hint = "欧洲" }
    "10" = @{ Code = "eu-west-1";      Name = "Ireland / 爱尔兰"; Hint = "欧洲" }
    "11" = @{ Code = "sa-east-1";      Name = "Sao Paulo / 圣保罗"; Hint = "南美" }
}

function Assert-Windows {
    if (-not $IsWindows -and -not ($env:OS -eq "Windows_NT")) {
        throw "This script must run on Windows PowerShell or PowerShell 7 on Windows."
    }
}

function Assert-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "Please run PowerShell as Administrator, then run this script again."
    }
}

function Get-ApexPath {
    param([string]$ProvidedPath)

    if ($ProvidedPath) {
        if (-not (Test-Path -LiteralPath $ProvidedPath)) {
            throw "Apex executable was not found: $ProvidedPath"
        }
        return (Resolve-Path -LiteralPath $ProvidedPath).Path
    }

    $candidates = @(
        "${env:ProgramFiles}\EA Games\Apex\r5apex.exe",
        "${env:ProgramFiles(x86)}\Origin Games\Apex\r5apex.exe",
        "${env:ProgramFiles(x86)}\Steam\steamapps\common\Apex Legends\r5apex.exe",
        "${env:ProgramFiles}\Steam\steamapps\common\Apex Legends\r5apex.exe"
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }

    if ($candidates.Count -gt 0) {
        return (Resolve-Path -LiteralPath $candidates[0]).Path
    }

    return $null
}

function Show-Regions {
    Write-Host ""
    Write-Host "Available regions:"
    foreach ($key in $RegionCatalog.Keys) {
        $region = $RegionCatalog[$key]
        Write-Host ("  {0,2}. {1,-42} {2,-18} {3}" -f $key, $region.Name, $region.Code, $region.Hint)
    }
    Write-Host ""
}

function Read-KeepRegions {
    Show-Regions
    Write-Host "Choose the regions you want to KEEP."
    Write-Host "Example: 1,2,3 means keep Tokyo, Hong Kong, Singapore and block the other listed AWS regions."
    $raw = Read-Host "Keep regions"

    if (-not $raw.Trim()) {
        throw "No region selected."
    }

    $selected = New-Object System.Collections.Generic.List[string]
    foreach ($item in ($raw -split ",")) {
        $value = $item.Trim()
        if (-not $value) { continue }

        if ($RegionCatalog.Contains($value)) {
            $selected.Add($RegionCatalog[$value].Code)
            continue
        }

        $knownCodes = $RegionCatalog.Values | ForEach-Object { $_.Code }
        if ($knownCodes -contains $value) {
            $selected.Add($value)
            continue
        }

        throw "Unknown region selection: $value"
    }

    return $selected.ToArray() | Select-Object -Unique
}

function Get-AwsCidrsToBlock {
    param([string[]]$RegionsToKeep)

    Write-Host "Downloading AWS IP ranges from $AwsIpRangesUrl ..."
    $data = Invoke-RestMethod -Uri $AwsIpRangesUrl -UseBasicParsing
    $knownRegions = $RegionCatalog.Values | ForEach-Object { $_.Code }

    $prefixes = $data.prefixes | Where-Object {
        $knownRegions -contains $_.region -and
        $RegionsToKeep -notcontains $_.region -and
        ($IncludeNonEc2 -or $_.service -eq "EC2")
    }

    return $prefixes |
        Select-Object -ExpandProperty ip_prefix -Unique |
        Sort-Object
}

function Remove-ApexRules {
    $rules = Get-NetFirewallRule -DisplayName "$RulePrefix*" -ErrorAction SilentlyContinue
    if (-not $rules) {
        Write-Host "No $RulePrefix firewall rules found."
        return
    }

    $count = @($rules).Count
    $rules | Remove-NetFirewallRule
    Write-Host "Removed $count firewall rule(s)."
}

function Show-Status {
    $rules = Get-NetFirewallRule -DisplayName "$RulePrefix*" -ErrorAction SilentlyContinue
    if (-not $rules) {
        Write-Host "No $RulePrefix firewall rules are installed."
        return
    }

    $rules |
        Sort-Object DisplayName |
        Format-Table DisplayName, Enabled, Direction, Action, Program -AutoSize
}

function Install-ApexRules {
    param(
        [string[]]$RegionsToKeep,
        [string]$ProgramPath
    )

    if (-not $RegionsToKeep -or $RegionsToKeep.Count -eq 0) {
        $RegionsToKeep = Read-KeepRegions
    }

    $unknown = $RegionsToKeep | Where-Object {
        $code = $_
        -not (($RegionCatalog.Values | ForEach-Object { $_.Code }) -contains $code)
    }
    if ($unknown) {
        throw "Unknown region code(s): $($unknown -join ', ')"
    }

    if (-not $ProgramPath) {
        $ProgramPath = Get-ApexPath -ProvidedPath $ApexPath
    }

    if (-not $ProgramPath) {
        Write-Host "Apex executable was not auto-detected."
        Write-Host "Rules will apply to any program. For safer rules, rerun with -ApexPath 'C:\...\r5apex.exe'."
    } else {
        Write-Host "Apex executable: $ProgramPath"
    }

    $cidrs = @(Get-AwsCidrsToBlock -RegionsToKeep $RegionsToKeep)
    if ($cidrs.Count -eq 0) {
        throw "No CIDR ranges found to block. Check the selected regions or provider data."
    }

    Write-Host "Keeping regions: $($RegionsToKeep -join ', ')"
    Write-Host "Blocking $($cidrs.Count) CIDR range(s) in batches of $BatchSize."

    Remove-ApexRules

    for ($i = 0; $i -lt $cidrs.Count; $i += $BatchSize) {
        $end = [Math]::Min($i + $BatchSize - 1, $cidrs.Count - 1)
        $batch = $cidrs[$i..$end]
        $index = [int]([Math]::Floor($i / $BatchSize) + 1)
        $name = "$RulePrefix-$Provider-$index"

        $params = @{
            DisplayName = $name
            Direction = "Outbound"
            Action = "Block"
            RemoteAddress = $batch
            Protocol = "Any"
            Profile = "Any"
            Description = "Apex region lock. Keep: $($RegionsToKeep -join ', '). Generated: $(Get-Date -Format s)"
        }

        if ($ProgramPath) {
            $params["Program"] = $ProgramPath
        }

        New-NetFirewallRule @params | Out-Null
    }

    Write-Host "Installed Apex region lock rules."
    Write-Host "Restart Apex, then check the in-game data center list."
}

Assert-Windows

switch ($Mode) {
    "list" {
        Show-Regions
    }
    "status" {
        Show-Status
    }
    "remove" {
        Assert-Admin
        Remove-ApexRules
    }
    "install" {
        Assert-Admin
        Install-ApexRules -RegionsToKeep $KeepRegions -ProgramPath (Get-ApexPath -ProvidedPath $ApexPath)
    }
}
