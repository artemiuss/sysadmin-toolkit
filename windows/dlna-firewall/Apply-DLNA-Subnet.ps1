[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidatePattern('^((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)/([1-9]|[12]\d|3[0-2])$')]
    [string]$Network = '192.168.1.0/24',
    [ValidateSet('Private','Domain','Any')][string]$Profile = 'Private'
)

$ErrorActionPreference = 'Stop'
if (-not $PSCmdlet.ShouldProcess("$Network ($Profile)", 'Allow inbound DLNA TCP 2869,10243 and UDP 1900')) { return }
$group = 'DLNA home subnet'
$scriptDirectory = Split-Path -Parent $PSCommandPath
$statusPath = Join-Path $scriptDirectory 'Apply-DLNA-Subnet.status.json'
$logPath = Join-Path $scriptDirectory 'Apply-DLNA-Subnet.log'
$result = [ordered]@{
    Status = 'running'
    StartedUtc = [DateTime]::UtcNow.ToString('o')
    Identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    Network = $network
    Rules = @()
}

function Save-Result {
    $result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $statusPath -Encoding UTF8
}

function Test-SameValues {
    param($Actual, $Expected)
    $left = @($Actual | ForEach-Object { ([string]$_).ToLowerInvariant().Replace('/255.255.255.0', '/24') } | Sort-Object -Unique)
    $right = @($Expected | ForEach-Object { ([string]$_).ToLowerInvariant().Replace('/255.255.255.0', '/24') } | Sort-Object -Unique)
    if ($left.Count -ne $right.Count) { return $false }
    for ($index = 0; $index -lt $left.Count; $index++) {
        if ($left[$index] -cne $right[$index]) { return $false }
    }
    return $true
}

function Test-RuleMatches {
    param($Rule, $Spec)
    if (-not $Rule) { return $false }
    if ($Rule.Enabled.ToString() -ne 'True' -or $Rule.Action.ToString() -ne 'Allow' -or
        $Rule.Direction.ToString() -ne 'Inbound' -or $Rule.Profile.ToString() -ne $Profile) { return $false }
    $port = $Rule | Get-NetFirewallPortFilter
    $address = $Rule | Get-NetFirewallAddressFilter
    $application = $Rule | Get-NetFirewallApplicationFilter
    $service = $Rule | Get-NetFirewallServiceFilter
    $interface = $Rule | Get-NetFirewallInterfaceFilter
    $interfaceType = $Rule | Get-NetFirewallInterfaceTypeFilter
    return (
        (Test-SameValues $port.Protocol $Spec.Protocol) -and
        (Test-SameValues $port.LocalPort $Spec.Ports) -and
        (Test-SameValues $port.RemotePort 'Any') -and
        (Test-SameValues $address.RemoteAddress $network) -and
        (Test-SameValues $address.LocalAddress 'Any') -and
        (Test-SameValues $application.Program 'Any') -and
        (Test-SameValues $service.Service 'Any') -and
        (Test-SameValues $interface.InterfaceAlias 'Any') -and
        (Test-SameValues $interfaceType.InterfaceType 'Any')
    )
}

try {
    Save-Result
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Administrator rights are required.'
    }
    foreach ($spec in @(
        @{ Name = 'DLNA-HomeSubnet-TCP'; Protocol = 'TCP'; Ports = @(2869, 10243) },
        @{ Name = 'DLNA-HomeSubnet-SSDP'; Protocol = 'UDP'; Ports = @(1900) }
    )) {
        $rule = Get-NetFirewallRule -PolicyStore PersistentStore -Name $spec.Name -ErrorAction SilentlyContinue
        if ($rule -and $rule.Group -ne $group) {
            throw ('A rule with this name belongs to another group: ' + $spec.Name)
        }
        $operation = 'unchanged'
        if (-not (Test-RuleMatches $rule $spec)) {
            $ruleArguments = @{
                Direction = 'Inbound'; Action = 'Allow'; Enabled = 'True'; Profile = $Profile
                RemoteAddress = $network; LocalAddress = 'Any'
                Protocol = $spec.Protocol; LocalPort = $spec.Ports; RemotePort = 'Any'
                Program = 'Any'; Service = 'Any'; InterfaceType = 'Any'; InterfaceAlias = 'Any'
                Description = ('DLNA access from home subnet ' + $network)
            }
            if ($rule) {
                Set-NetFirewallRule -PolicyStore PersistentStore -Name $spec.Name @ruleArguments
                $operation = 'repaired'
            } else {
                New-NetFirewallRule -PolicyStore PersistentStore -Name $spec.Name `
                    -DisplayName $spec.Name -Group $group @ruleArguments | Out-Null
                $operation = 'created'
            }
            $rule = Get-NetFirewallRule -PolicyStore PersistentStore -Name $spec.Name
            if (-not (Test-RuleMatches $rule $spec)) {
                throw ('Rule verification failed: ' + $spec.Name)
            }
            Add-Content -LiteralPath $logPath -Encoding UTF8 -Value (
                [DateTime]::UtcNow.ToString('o') + ' ' + $operation + ' ' + $spec.Name
            )
        }
        $result.Rules += [pscustomobject]@{
            Name = $spec.Name; Operation = $operation; Protocol = $spec.Protocol
            LocalPorts = $spec.Ports; RemoteAddress = $network; Profile = $Profile
        }
    }
    $result.Status = 'success'
    $result.CompletedUtc = [DateTime]::UtcNow.ToString('o')
    Save-Result
    exit 0
} catch {
    $result.Status = 'failed'
    $result.Error = $_.Exception.Message
    $result.CompletedUtc = [DateTime]::UtcNow.ToString('o')
    try {
        Save-Result
        Add-Content -LiteralPath $logPath -Encoding UTF8 -Value ($result.CompletedUtc + ' ERROR ' + $result.Error)
    } catch {}
    exit 1
}
