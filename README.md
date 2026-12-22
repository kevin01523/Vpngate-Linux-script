# VPNGate Linux Scripts

Two Bash utilities for listing public VPNGate servers and connecting to them with the SoftEther VPN Client on Linux:

- `vpngate-select.sh` requests a DHCP lease directly with `dhclient`.
- `vpnselect-nm.sh` uses NetworkManager to request a DHCP lease and is intended for systems using NetworkManager, including PikaOS.

Both scripts fetch the current VPNGate server list, connect to a selected server with SoftEther, and configure policy routing.

## Features

- Fetches the latest server list from the VPNGate API
- Displays server IP, host name, speed, latency, uptime, country, protocol, and port
- Sorts servers by uptime, latency, or country
- Probes server TCP ports and tries standard SoftEther ports
- Requests an IPv4 address from the VPN server via DHCP
- Verifies VPN traffic and configures policy routing and NAT
- Provides connect, disconnect, status, and restore workflows

## Requirements

- Linux with a working network connection
- Root or `sudo` access
- SoftEther VPN Client, with `vpncmd` and `vpnclient` available in `PATH`
- A VPNGate server that accepts a SoftEther TCP connection and provides DHCP
- The following command-line tools:
  - `curl`
  - `ip`
  - `iptables`
  - `ping`
  - `awk`
  - `base64`
  - `timeout`

Install the common dependencies on Debian or Ubuntu:

```bash
sudo apt update
sudo apt install curl iproute2 iptables iputils-ping coreutils
```

For `vpngate-select.sh`, install the DHCP client:

```bash
sudo apt install isc-dhcp-client
```

For `vpnselect-nm.sh`, NetworkManager must be installed and running, with `nmcli` available:

```bash
sudo apt install network-manager
```

Install the SoftEther VPN Client separately and ensure that `vpncmd` and `vpnclient` are executable and available in `PATH`.

## Installation

```bash
git clone https://github.com/kevin01523/Vpngate-Linux-script.git
cd Vpngate-Linux-script
chmod +x vpngate-select.sh vpnselect-nm.sh
```

## Usage

### DHCP client version: `vpngate-select.sh`

```bash
sudo ./vpngate-select.sh
```

This version uses `dhclient` to request a lease from the VPN server and applies the received IPv4 address to the VPN interface.

### NetworkManager version: `vpnselect-nm.sh`

```bash
sudo ./vpnselect-nm.sh
```

This version creates a temporary NetworkManager Ethernet profile for `vpn_vpn`, requests an IPv4 DHCP lease, and keeps the VPN default route out of the main routing table. The profile is removed when disconnecting.

Both versions support `status`, `disconnect`, and `restore` commands. For example:

```bash
# Display VPN interface, routing, and internet status
sudo ./vpnselect-nm.sh status

# Disconnect and clean up VPN routes and rules
sudo ./vpnselect-nm.sh disconnect

# Restore the normal network setup (same cleanup behavior as disconnect)
sudo ./vpnselect-nm.sh restore
```

Use either script name with these commands. Running a script without a command starts the interactive server selector.

The server list is paginated and sorted by uptime by default. At the prompt:

- Enter a server number to connect
- Enter `n` for the next page
- Enter `r` to refresh the server list
- Enter `s` to cycle through sorting by uptime, ping, and country
- Enter `x` to exit

The fetched server list is cached at `/tmp/vpngate-servers.csv`.

## Connection Setup

Both scripts start or restart the SoftEther client, fetch and sort the server list, test available TCP ports, connect to the selected server, request a DHCP lease, and configure policy routing.

The scripts differ in how they request DHCP:

- `vpngate-select.sh` uses `dhclient` and applies the lease to `vpn_vpn`.
- `vpnselect-nm.sh` creates a temporary NetworkManager profile and obtains the lease through NetworkManager.

The NetworkManager profile uses `ipv4.never-default` so NetworkManager does not replace the host's main default route. Both scripts add the VPN policy route separately and keep the VPN server endpoint reachable over the original network.

Both scripts verify that a public-IP request is routed through `vpn_vpn`.

Disconnect and restore clean up the SoftEther account session, policy routing rules, routes in routing table `100`, the NAT MASQUERADE rule, and the VPN interface address and link state. The NetworkManager version also removes its temporary `vpngate-softether` profile.

## Troubleshooting

### Root permission error

The scripts manage network interfaces and firewall rules. Run them with `sudo` or as root.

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

### DHCP lease cannot be obtained

For `vpngate-select.sh`, confirm that `isc-dhcp-client` is installed. For `vpnselect-nm.sh`, confirm that NetworkManager is running. The selected VPN server must also provide DHCP on its VPN hub. Try another server if no lease is offered.

### Public IP verification fails

The scripts check that the system route uses `vpn_vpn` and request the public IP through that interface using `https://ifconfig.me`. If the IP service is unavailable or the request fails, routed internet connectivity could not be verified.

## Security and Privacy

VPNGate servers are public, independently operated VPN endpoints. Traffic sent through a public VPN server can be observed or logged by its operator. Use these scripts only where permitted and for services that support the security and privacy needs of your use case.

These scripts change system routing and firewall state. Review them before use.

## License

This project is licensed under the GNU Affero General Public License v3.0 (AGPL-3.0). See [LICENSE](LICENSE) for the full text.
