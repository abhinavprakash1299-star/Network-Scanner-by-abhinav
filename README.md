# PowerShell LAN Scanner

A fast, zero-dependency Windows PowerShell script to discover devices connected to a local `/24` IPv4 network.

Unlike basic ping-only scripts, it combines **asynchronous ICMP pings** with Windows' **ARP neighbor table (`Get-NetNeighbor`)** so devices that drop ICMP echo requests (such as smartphones or firewalled PCs) are still detected.

## Features
- **Parallel ICMP Ping Sweep:** Uses .NET `SendPingAsync` to probe `.1`–`.254` concurrently.
- **ARP Cache Discovery:** Inspects `Get-NetNeighbor` to surface silent hosts that responded to ARP even when ICMP is blocked.
- **Parallel Reverse DNS:** Resolves local hostnames concurrently via `GetHostEntryAsync` with a short timeout.
- **Zero External Dependencies:** Runs natively on Windows PowerShell 5.1+.

## Requirements
- Windows 10 / 11 (or Windows Server with `NetTCPIP` module)
- Windows PowerShell 5.1 or PowerShell 7+

## Usage

Run with default settings (`192.168.1.0/24`, `600 ms` timeout):
```powershell
powershell -ExecutionPolicy Bypass -File .\scan-network.ps1
```

Scan a custom `/24` subnet and timeout:
```powershell
.\scan-network.ps1 -Subnet "192.168.0" -TimeoutMs 500
```

## Example Output

```text
Interface: Wi-Fi | Local IP: 192.168.1.100/24

IP            ICMP     ARP_State MAC               Hostname
--            ----     --------- ---               --------
192.168.1.1   12 ms    Reachable AA-BB-CC-11-22-33 router.local
192.168.1.15  No reply Reachable 02-11-22-33-44-55
192.168.1.42  18 ms    Probe     00-1A-2B-3C-4D-5E WORKSTATION-01
192.168.1.100 0 ms     LocalHost 00-11-22-33-44-55 MY-LAPTOP

Total devices detected: 4
```

## Notes on Device Identification
- **ICMP `No reply` with `Reachable` / `Probe`:** The host is on the network and answered ARP, but its firewall or OS is dropping ICMP ping packets.
- **Randomized MAC Addresses:** If the second hex character of the MAC address is `2`, `6`, `A`, or `E` (e.g., `02-...`, `C2-...`), the locally administered bit is set—typically indicating Wi-Fi MAC randomization on modern iOS, Android, or Windows devices.

## Disclaimer
Use this script only on networks you own or have explicit authorization to administer.
