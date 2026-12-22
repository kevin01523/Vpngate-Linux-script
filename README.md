# VPNGate Linux Script

A Bash utility for browsing public VPNGate servers and connecting to one with the SoftEther VPN Client on Linux.

The script downloads the current VPNGate server list, reads each server's OpenVPN configuration to find TCP endpoints, and sets up a routed VPN connection using the IPv4 lease provided by the selected VPN server.

## Features

- Fetches the current server list from the VPNGate API
- Displays server IP, host name, speed, latency, uptime, country, protocol, and port
- Sorts servers by uptime, ping, or country
- Probes server-specific TCP ports and standard SoftEther ports
- Requests an IPv4 address, subnet mask, and optional gateway from the VPN server over DHCP
- Checks for traffic on the VPN interface and verifies internet access through it
- Configures policy routing and NAT for VPN traffic
- Provides status, disconnect, restore, and server-list refresh workflows

## Requirements

- Debian GNU/Linux with a working network connection
- Root or `sudo` access
- SoftEther VPN Client installed, with `vpncmd` and `vpnclient` available in `PATH`
- The following runtime commands:
  - `bash`
  - `curl`
  - `ip` (`iproute2`)
  - `iptables`
  - `ping` (`iputils-ping`)
  - `dhclient` (`isc-dhcp-client`)
  - `awk` (`mawk` or another compatible implementation)
  - `base64`, `timeout`, `seq`, and other standard utilities (`coreutils`)
  - `grep`

The script uses `dhclient` to request a lease on the VPN interface. Installing only another DHCP client does not provide the `dhclient` command it calls.

## Install on Debian

Install the script's Debian-packaged runtime dependencies:

```bash
sudo apt update
sudo apt install bash coreutils grep mawk curl iproute2 iptables iputils-ping isc-dhcp-client git
```

The SoftEther VPN Client is also required, but it is not available in the current Debian stable package suite. Install it separately using SoftEther's official Linux installation instructions, and ensure both `vpnclient` and `vpncmd` are in `PATH`. Verify the commands before continuing:

```bash
command -v vpnclient
command -v vpncmd
command -v dhclient
```

Get the script and make it executable:

```bash
git clone https://github.com/kevin01523/Vpngate-Linux-script.git
cd Vpngate-Linux-script
chmod +x vpngate-select.sh
```

## Usage

Start the interactive server selector:

```bash
sudo ./vpngate-select.sh
```

The list is paginated and sorted by uptime by default. At the prompt:

- Enter a server number to connect
- Enter `n` to show the next page, when available
- Enter `r` to refresh the server list
- Enter `s` to cycle through uptime, ping, and country sorting
- Enter `x` to exit

The downloaded server list is cached at `/tmp/vpngate-servers.csv`.

Other modes:

```bash
# Show SoftEther status, VPN interface, routes, and internet connectivity
sudo ./vpngate-select.sh status

# Disconnect and remove the script's VPN routing/NAT configuration
sudo ./vpngate-select.sh disconnect

# Restore the normal network setup (same cleanup behavior as disconnect)
sudo ./vpngate-select.sh restore
```

## Connection and Routing

When you select a server, the script:

1. Checks that the SoftEther client daemon is available and creates the `VPN` virtual network adapter if needed.
2. Tests TCP ports from the server configuration, then tries standard SoftEther ports.
3. Creates and connects the SoftEther account named `vpngate`.
4. Runs `dhclient` on `vpn_vpn` to request an IPv4 lease. The address, subnet prefix, and optional gateway are read from the lease; the VPN address is not hard-coded.
5. Adds the VPN server route, LAN route, VPN subnet route, and a policy routing rule using table `100` and priority `100`.
6. Adds a MASQUERADE rule for traffic leaving `vpn_vpn`.
7. Confirms the route to the internet uses `vpn_vpn` and attempts an IPv4 request through that interface to `https://ifconfig.me`.

The server list and selected VPN endpoint are separate: the public IP reported by `ifconfig.me` is the egress IP observed through the tunnel and may differ from the selected server's connection IP.

The `disconnect` and `restore` modes disconnect the `vpngate` account, remove rules at priority `100`, flush routing table `100`, remove the script's MASQUERADE rule, clear addresses on `vpn_vpn`, and bring that interface down. Review these effects before running the script on a host with other software using the same interface, routing table, or rule priority.

## Troubleshooting

### SoftEther daemon is unavailable

Confirm both SoftEther commands are installed and available:

```bash
command -v vpnclient
command -v vpncmd
```

Check the service name used by your SoftEther installation:

```bash
systemctl list-units --type=service | grep -i softether
```

### DHCP request fails

Confirm ISC DHCP client is installed:

```bash
command -v dhclient
dhclient --version
```

Some VPNGate servers may not provide a lease or may be temporarily offline. Try another server or refresh the list.

### No servers are returned

VPNGate may be temporarily unreachable. Check connectivity, refresh with `r`, or remove the cached list and run the script again:

```bash
rm -f /tmp/vpngate-servers.csv
```

### No working TCP port is found

Some servers may only expose UDP, reject TCP connections, or be offline. SoftEther requires TCP for the connection this script creates; try another server.

### VPN internet verification fails

The script checks that the route uses `vpn_vpn` and makes a request through that interface to `https://ifconfig.me`. A VPN server may establish a session but fail to provide internet access, or the verification service may be unavailable.

## Security and Privacy

VPNGate servers are public and independently operated. Their operators may be able to observe or log traffic sent through their servers. Use public VPN endpoints only where permitted and where their privacy and security properties are suitable.

This script changes system routing, interface addresses, and firewall state. Review the script before running it, and run it only with the privileges needed to manage those settings.
