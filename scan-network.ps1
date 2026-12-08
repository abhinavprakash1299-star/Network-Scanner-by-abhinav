param(
    [string]$Subnet = "192.168.1",
    [int]$TimeoutMs = 600
)

$localNet = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -like "$Subnet.*" } |
    Select-Object -First 1

if ($localNet) {
    $adapter = Get-NetAdapter -InterfaceIndex $localNet.InterfaceIndex -ErrorAction SilentlyContinue
    Write-Output ("Interface: {0} | Local IP: {1}/{2}" -f $localNet.InterfaceAlias, $localNet.IPAddress, $localNet.PrefixLength)
}

$ips = 1..254 | ForEach-Object { "$Subnet.$_" }

# Trigger both ICMP replies and ARP resolution across the subnet
$probes = @()
$syncErrors = 0
foreach ($ip in $ips) {
    $ping = New-Object System.Net.NetworkInformation.Ping
    try {
        $task = $ping.SendPingAsync($ip, $TimeoutMs)
        $probes += [PSCustomObject]@{
            IP   = $ip
            Ping = $ping
            Task = $task
        }
    } catch {
        $syncErrors++
        $ping.Dispose()
        if ($syncErrors -ge 5 -and $probes.Count -eq 0) {
            Write-Error "ICMP ping blocked or failed synchronously: $($_.Exception.Message)"
            exit 1
        }
    }
}

if ($probes.Count -gt 0) {
    try {
        [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$probes.Task)
    } catch {
        # Individual task faults are inspected below
    }
}

Start-Sleep -Milliseconds 250

$pingMap = @{}
foreach ($probe in $probes) {
    if (-not $probe.Task.IsFaulted) {
        $reply = $probe.Task.Result
        if ($reply.Status -eq 'Success') {
            $pingMap[$probe.IP] = $reply.RoundtripTime
        }
    }
    $probe.Ping.Dispose()
}

# Read ARP neighbor cache (detects devices that drop ICMP ping but answer ARP)
$neighborParams = @{ AddressFamily = 'IPv4'; ErrorAction = 'SilentlyContinue' }
if ($localNet) {
    $neighborParams['InterfaceIndex'] = $localNet.InterfaceIndex
}

$arpMap = @{}
Get-NetNeighbor @neighborParams | Where-Object {
    $_.IPAddress -like "$Subnet.*" -and
    $_.IPAddress -ne "$Subnet.255" -and
    $_.State -in @('Reachable', 'Stale', 'Delay', 'Probe', 'Permanent') -and
    $_.LinkLayerAddress -and
    $_.LinkLayerAddress -ne '00-00-00-00-00-00' -and
    $_.LinkLayerAddress -ne 'FF-FF-FF-FF-FF-FF'
} | ForEach-Object {
    $arpMap[$_.IPAddress] = [PSCustomObject]@{
        MAC   = $_.LinkLayerAddress
        State = $_.State.ToString()
    }
}

# Combine ICMP-reachable and ARP-discovered IPs
$allDiscovered = @($pingMap.Keys) + @($arpMap.Keys)
if ($localNet) { $allDiscovered += $localNet.IPAddress }
$uniqueIps = $allDiscovered | Sort-Object -Unique { [int]($_.Split('.')[-1]) }

# Resolve hostnames in parallel with a short wait
$dnsTasks = @{}
foreach ($ip in $uniqueIps) {
    try {
        $dnsTasks[$ip] = [System.Net.Dns]::GetHostEntryAsync($ip)
    } catch {
        $dnsTasks[$ip] = $null
    }
}

$waitTasks = @($dnsTasks.Values | Where-Object { $_ -ne $null })
if ($waitTasks.Count -gt 0) {
    try {
        [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$waitTasks, 1500) | Out-Null
    } catch {
        # Ignore individual DNS lookup failures
    }
}

$results = foreach ($ip in $uniqueIps) {
    $isLocal = ($localNet -and $ip -eq $localNet.IPAddress)
    $icmpRtt = if ($pingMap.ContainsKey($ip)) { "$($pingMap[$ip]) ms" } else { "No reply" }
    $mac = if ($isLocal -and $adapter) {
        $adapter.MacAddress
    } elseif ($arpMap.ContainsKey($ip)) {
        $arpMap[$ip].MAC
    } else {
        ""
    }
    $arpState = if ($isLocal) {
        "LocalHost"
    } elseif ($arpMap.ContainsKey($ip)) {
        $arpMap[$ip].State
    } else {
        ""
    }

    $hostname = ""
    $dnsTask = $dnsTasks[$ip]
    if ($dnsTask -and $dnsTask.IsCompleted -and -not $dnsTask.IsFaulted -and $dnsTask.Result) {
        $hostname = $dnsTask.Result.HostName
    } elseif ($isLocal) {
        $hostname = $env:COMPUTERNAME
    }

    [PSCustomObject]@{
        IP        = $ip
        ICMP      = $icmpRtt
        ARP_State = $arpState
        MAC       = $mac
        Hostname  = $hostname
    }
}

if ($results) {
    $results | Format-Table -AutoSize
    Write-Output ("Total devices detected: {0}" -f @($results).Count)
} else {
    Write-Output "No devices detected."
}
