# VPNGate Linux Scripts

A pair of Bash utilities for listing public VPNGate servers and connecting to them with the SoftEther VPN Client on Linux.

Both scripts fetch the current VPNGate server list, identify available TCP endpoints, connect with SoftEther, and configure policy routing. They differ in how they configure the VPN interface:

- `vpngate-select.sh` is the original version and assigns a fixed VPN address.
- `vpnselect-nm.sh` is the NetworkManager version. It requests an address from the VPN server via DHCP and is recommended for PikaOS and other NetworkManager systems.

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

The NetworkManager variant additionally requires NetworkManager to be running, with `nmcli` available. Install the common dependencies on Debian or Ubuntu with:

```bash
sudo apt update
sudo apt install curl iproute2 iptables iputils-ping coreutils
```

For `vpnselect-nm.sh`, also install NetworkManager if it is not already present:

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

### Original version: `vpngate-select.sh`

```bash
sudo ./vpngate-select.sh
```

This version uses the original fixed VPN-interface address setup and does not request a DHCP lease.

### NetworkManager version: `vpnselect-nm.sh`

```bash
sudo ./vpnselect-nm.sh
```

This version creates a temporary Ethernet profile for `vpn_vpn`, requests an IPv4 DHCP lease, and keeps the VPN default route out of the main routing table. It removes the profile on disconnect.

Both versions share the same interactive selector and support `status`, `disconnect`, and `restore` commands. For example:

```bash
# Inspect status
sudo ./vpnselect-nm.sh status

# Disconnect and clean up routes
sudo ./vpnselect-nm.sh disconnect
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
sudo ./vpnselect-nm.sh status

# Disconnect the VPN and remove VPN routing/NAT rules
sudo ./vpnselect-nm.sh disconnect

# Restore the normal network setup (same cleanup behavior as disconnect)
sudo ./vpnselect-nm.sh restore
```

Running the script without a recognized command starts the interactive selector.

## Connection Setup

Both versions start or restart the SoftEther client, fetch and sort the server list, test available TCP ports, connect to the selected server, and configure policy routing.

The versions differ at interface setup:

- `vpngate-select.sh` assigns `10.10.10.2/24` manually.
- `vpnselect-nm.sh` asks NetworkManager for an IPv4 DHCP lease and uses the address and gateway it receives.

The NetworkManager version sets `ipv4.never-default` on its temporary profile so NetworkManager does not replace the host's main default route. The script adds the VPN policy route separately and keeps the VPN server endpoint reachable over the original network.

The NetworkManager version verifies that the route to a public IP uses `vpn_vpn` and fetches an external IP while bound to that interface. The original version instead compares the reported public IP with the selected VPNGate server IP.

The NetworkManager version can disconnect its account and remove the following networking state:

- The `vpngate` SoftEther account session
- Policy routing rules using priority `100`
- Routes in routing table `100`
- The NAT MASQUERADE rule on `vpn_vpn`
- The address and link state of `vpn_vpn`
- The temporary `vpngate-softether` NetworkManager connection profile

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

### NetworkManager version cannot obtain a DHCP lease

The selected VPN server must provide DHCP on its VPN hub, and NetworkManager must be running. `vpnselect-nm.sh` creates an Ethernet profile for `vpn_vpn` with automatic connection disabled and no default route; it removes that profile when disconnecting. Try another server if no lease is offered.

### Public IP verification fails

For `vpnselect-nm.sh`, the script checks that the system route uses `vpn_vpn` and requests the public IP through that interface using `https://ifconfig.me`. For `vpngate-select.sh`, it compares the reported public IP to the selected server IP. If the IP service is unavailable or the reported IP differs, the VPN session may still be established, but routed internet connectivity could not be verified by that check.

## Security and Privacy

VPNGate servers are public, independently operated VPN endpoints. Traffic sent through a public VPN server can be observed or logged by its operator. Use this script only where permitted and for services that support the security and privacy needs of your use case.

This script changes system routing and firewall state and should be reviewed before use.

## License

This project is licensed under the GNU Affero General Public License v3.0 (AGPL-3.0). See [LICENSE](LICENSE) for the full text.
