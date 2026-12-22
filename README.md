# VPNGate Linux Script

A Bash utility for listing public VPNGate servers and connecting to them with the SoftEther VPN Client on Linux.

The script downloads the current VPNGate server list, decodes each server's OpenVPN configuration, identifies available TCP endpoints, and creates a routed VPN connection through SoftEther.

## Features

- Fetches the latest server list from the VPNGate API
- Displays IP address, host name, speed, latency, uptime, country, protocol, and port
- Sorts servers by uptime, latency, or country
- Probes standard and server-specific TCP ports
- Verifies that frames are flowing through the VPN interface
- Configures policy routing and NAT for VPN traffic
- Provides connect, disconnect, status, and cache refresh workflows

## Requirements

- Linux with a working network connection
- Root/sudo access
- SoftEther VPN Client with `vpncmd` and `vpnclient` available in `PATH`
- A working `systemd` SoftEther service named `softether-vpnclient` for daemon error details
- The following command-line tools:
  - `curl`
  - `ip`
  - `iptables`
  - `ping`
  - `awk`
  - `base64`
  - `timeout`

Install the common dependencies on Debian or Ubuntu with:

```bash
sudo apt update
sudo apt install curl iproute2 iptables iputils-ping coreutils
```

Install the SoftEther VPN Client separately and ensure that `vpncmd` and `vpnclient` are executable and available in `PATH`.

## Installation

```bash
git clone https://github.com/kevin01523/Vpngate-Linux-script.git
cd Vpngate-Linux-script
chmod +x vpngate-select.sh
```

## Usage

Run the interactive server selector:

```bash
sudo ./vpngate-select.sh
```

The server list is paginated and sorted by uptime by default. At the prompt:

- Enter a server number to connect
- Enter `n` for the next page
- Enter `r` to refresh the server list
- Enter `s` to cycle through sorting by uptime, ping, and country
- Enter `x` to exit

The fetched server list is cached at `/tmp/vpngate-servers.csv`.

Additional commands:

```bash
# Display VPN interface, routing, and internet status
sudo ./vpngate-select.sh status

# Disconnect the VPN and remove VPN routing/NAT rules
sudo ./vpngate-select.sh disconnect

# Restore the normal network setup (same cleanup behavior as disconnect)
sudo ./vpngate-select.sh restore
```

Running the script without a recognized command starts the interactive selector.

## How It Works

1. Starts or restarts the SoftEther VPN client daemon if needed.
2. Downloads and caches the VPNGate server list.
3. Selects the first available TCP endpoint from each server configuration.
4. Lets you sort and choose a server interactively.
5. Tests server-specific TCP ports, then tries standard SoftEther ports if needed.
6. Creates or updates the `vpngate` SoftEther account and connects to it.
7. Assigns `10.10.10.2/24` to the `vpn_vpn` interface.
8. Adds a routing table and policy rule so relevant traffic is sent through the VPN.
9. Adds a MASQUERADE rule for traffic leaving the VPN interface.
10. Checks the public IP and reports the connection status.

The script can disconnect its own account and remove the following networking state:

- The `vpngate` SoftEther account session
- Policy routing rules using priority `100`
- Routes in routing table `100`
- The NAT MASQUERADE rule on `vpn_vpn`
- The address and link state of `vpn_vpn`

## Troubleshooting

### Root permission error

The script manages network interfaces and firewall rules. Run it with `sudo` or as root.

### SoftEther daemon cannot be reached

Check the service and recent logs:

```bash
systemctl status softether-vpnclient
journalctl -u softether-vpnclient --no-pager -n 20
```

Confirm that both executables are available:

```bash
command -v vpncmd
command -v vpnclient
```

### No servers are returned

VPNGate may be temporarily unreachable or may reject the request. Refresh with `r`, verify direct API access with `curl`, or remove the stale cache:

```bash
rm -f /tmp/vpngate-servers.csv
```

### No working TCP port is found

Some VPNGate servers only expose UDP, do not accept TCP connections, or are temporarily offline. Try another server or refresh the list.

### Public IP verification fails

The script verifies the public IP with `https://ifconfig.me`. If that service is unavailable or returns a different address because of network or DNS behavior, the connection can be cleaned up by the script even if the VPN tunnel itself is established.

## Security and Privacy

VPNGate servers are public, independently operated VPN endpoints. Traffic sent through a public VPN server can be observed or logged by its operator. Use this script only where permitted and for services that support the security and privacy needs of your use case.

This script changes system routing and firewall state and should be reviewed before use.
