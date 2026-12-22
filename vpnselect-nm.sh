#!/bin/bash
# vpngate-select.sh - pick a VPNGate server by number
# Usage: sudo ./vpnselect-nm.sh [disconnect|restore|status]

VPNCMD="vpncmd"
VPNCLIENT="vpnclient"
NMCLI="nmcli"
API="https://www.vpngate.net/api/iphone/"
VPN_IF="vpn_vpn"
NM_CONNECTION="vpngate-softether"
TABLE=100
PAGE_SIZE=20
SORT_MODE="uptime"
STANDARD_PORTS=(443 992 1194 5555)
CACHE="/tmp/vpngate-servers.csv"

if [ "$(id -u)" -ne 0 ]; then
    echo "Please run as root (sudo)."
    exit 1
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

in_list() {
    local needle=$1 x
    shift
    for x in "$@"; do
        [ "$x" = "$needle" ] && return 0
    done
    return 1
}

fmt_uptime() {
    local ms=${1:-0}
    [[ "$ms" =~ ^[0-9]+$ ]] || { echo "-"; return; }
    local d=$((ms / 86400000)) h=$(( (ms % 86400000) / 3600000 ))
    if [ "$d" -gt 0 ]; then echo "${d}d ${h}h"; else echo "${h}h"; fi
}

fmt_mbps() {
    awk -v s="$1" 'BEGIN { if (s ~ /^[0-9]+$/) printf "%.1f Mbps", s/1000000; else print "-" }'
}

# ---------------------------------------------------------------------------
# Daemon, network detection and cleanup
# ---------------------------------------------------------------------------

ensure_daemon() {
    if $VPNCMD localhost /client /cmd:About >/dev/null 2>&1; then
        return 0
    fi
    $VPNCLIENT stop >/dev/null 2>&1
    sleep 2
    $VPNCLIENT start >/dev/null 2>&1
    sleep 3
    if ! $VPNCMD localhost /client /cmd:About >/dev/null 2>&1; then
        echo "ERROR: Cannot connect to SoftEther daemon."
        echo "Check: journalctl -u softether-vpnclient --no-pager -n 20"
        exit 1
    fi
}

detect_lan() {
    local def
    def=$(ip route show default | head -1)
    LAN_IF=$(awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' <<< "$def")
    GATEWAY=$(awk '{for(i=1;i<=NF;i++) if($i=="via") print $(i+1)}' <<< "$def")
    if [ -z "$LAN_IF" ]; then
        echo "ERROR: No default route found."
        return 1
    fi
    LAN_NET=$(ip route show dev "$LAN_IF" proto kernel scope link | head -1 | awk '{print $1}')
}

release_dhcp() {
    if command -v "$NMCLI" >/dev/null 2>&1; then
        $NMCLI connection down id "$NM_CONNECTION" >/dev/null 2>&1
        $NMCLI connection delete id "$NM_CONNECTION" >/dev/null 2>&1
    fi
}

cleanup() {
    release_dhcp
    $VPNCMD localhost /client /cmd:AccountDisconnect vpngate >/dev/null 2>&1
    while ip rule del priority 100 lookup $TABLE 2>/dev/null; do :; done
    ip route flush table $TABLE 2>/dev/null
    iptables -t nat -D POSTROUTING -o "$VPN_IF" -j MASQUERADE 2>/dev/null
    ip addr flush dev "$VPN_IF" 2>/dev/null
    ip link set "$VPN_IF" down 2>/dev/null
}

report_net() {
    if ping -c 1 -W 3 8.8.8.8 >/dev/null 2>&1; then
        echo "  Internet: OK"
    else
        echo "  Internet: FAIL"
    fi
    local pub
    pub=$(curl -s --max-time 5 https://ifconfig.me 2>/dev/null)
    echo "  Public IP: ${pub:-could not determine}"
}

# ---------------------------------------------------------------------------
# Status and disconnect modes
# ---------------------------------------------------------------------------

if [ "$1" = "status" ]; then
    echo "=== SoftEther Status ==="
    $VPNCMD localhost /client /cmd:AccountStatusGet vpngate 2>/dev/null | grep -E "Session Status|Latency|Server|Build" || echo "Not connected / no account."
    echo ""
    echo "=== Interface ==="
    ip -4 addr show "$VPN_IF" 2>/dev/null || echo "Interface $VPN_IF not found."
    echo ""
    echo "=== Default Route (main table) ==="
    ip route show default
    echo ""
    echo "=== VPN Routing (table $TABLE) ==="
    ip route show table $TABLE
    echo ""
    report_net
    exit 0
fi

if [ "$1" = "disconnect" ] || [ "$1" = "restore" ]; then
    ensure_daemon
    cleanup
    echo "Disconnected. Verifying..."
    sleep 2
    report_net
    DEFAULT_DEV=$(ip route show default | head -1 | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
    if [ "$DEFAULT_DEV" != "$VPN_IF" ]; then
        echo "  Default route: $DEFAULT_DEV (OK)"
    else
        echo "  WARNING: Default route is on $VPN_IF!"
    fi
    echo "Done."
    exit 0
fi

ensure_daemon
$VPNCMD localhost /client /cmd:NicCreate VPN >/dev/null 2>&1

# ---------------------------------------------------------------------------
# Config endpoints (base64 config in the CSV's last column)
# ---------------------------------------------------------------------------

# Sets ENDPOINTS to "proto port" entries, e.g. "tcp 443"
endpoints_from_b64() {
    local b64=$1 cfg proto kind a b c pr
    ENDPOINTS=()
    cfg=$(printf '%s' "$b64" | base64 -d 2>/dev/null | tr -d '\r')
    [ -z "$cfg" ] && return

    proto=$(awk '$1=="proto"{print $2; exit}' <<< "$cfg")
    proto=${proto:-udp}

    while read -r kind a b c; do
        [ "$kind" = "remote" ] || continue
        [[ "$b" =~ ^[0-9]+$ ]] || continue
        pr=${c:-$proto}
        in_list "$pr $b" "${ENDPOINTS[@]}" || ENDPOINTS+=("$pr $b")
    done <<< "$cfg"
}

# Sets ENDPOINTS for the server with the given IP, from the cached CSV
ovpn_endpoints() {
    local ip=$1 b64
    b64=$(awk -F',' -v ip="$ip" '$2==ip {print $NF; exit}' "$CACHE")
    endpoints_from_b64 "$b64"
}

# ---------------------------------------------------------------------------
# Server list
# ---------------------------------------------------------------------------

sort_servers() {
    case "$SORT_MODE" in
        ping)    mapfile -t ALL_SERVERS < <(printf '%s\n' "${ALL_SERVERS[@]}" | sort -t'|' -k3,3 -n) ;;
        country) mapfile -t ALL_SERVERS < <(printf '%s\n' "${ALL_SERVERS[@]}" | sort -t'|' -k5,5) ;;
        *)       mapfile -t ALL_SERVERS < <(printf '%s\n' "${ALL_SERVERS[@]}" | sort -t'|' -k6,6 -nr) ;;
    esac
}

# Record: host|ip|ping|speed|country|uptime|proto|port
fetch_servers() {
    echo "Fetching VPNGate servers..."
    echo ""
    local response raw rec host ip ping speed country uptime b64
    local best_proto best_port ep p n
    response=$(curl -s --max-time 20 -H "User-Agent: Mozilla/5.0" "$API")
    if ! echo "$response" | head -1 | grep -q "^\*vpn_servers"; then
        echo "ERROR: API returned unexpected data."
        return 1
    fi
    printf '%s\n' "$response" | tr -d '\r' > "$CACHE"

    mapfile -t raw < <(grep -v '^[*#]' "$CACHE" | \
        awk -F',' 'NF > 10 {print $1"|"$2"|"$4"|"$5"|"$7"|"$9"|"$NF}')
    if [ ${#raw[@]} -eq 0 ]; then
        echo "No servers available."
        return 1
    fi

    echo "Reading server configs for protocol and port..."
    ALL_SERVERS=()
    for rec in "${raw[@]}"; do
        IFS='|' read -r host ip ping speed country uptime b64 <<< "$rec"
        endpoints_from_b64 "$b64"
        best_proto=""
        best_port=""
        for ep in "${ENDPOINTS[@]}"; do
            p=${ep%% *}
            n=${ep##* }
            if [ -z "$best_port" ] || { [[ $p == tcp* ]] && [[ $best_proto != tcp* ]]; }; then
                best_proto=$p
                best_port=$n
            fi
        done
        ALL_SERVERS+=("$host|$ip|$ping|$speed|$country|$uptime|${best_proto:--}|${best_port:--}")
    done
    sort_servers
}

# ---------------------------------------------------------------------------
# Port probing and tunnel setup
# ---------------------------------------------------------------------------

probe_port() {
    timeout 3 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null
}

# Sets OPEN_PORTS to the subset of the given ports that accept TCP connections
probe_ports() {
    local ip=$1 p
    shift
    OPEN_PORTS=()
    echo "  Probing $ip: $*"
    for p in "$@"; do
        if probe_port "$ip" "$p"; then
            echo "    $p: open"
            OPEN_PORTS+=("$p")
        else
            echo "    $p: closed/filtered"
        fi
    done
}

# Sets DHCP_IP, DHCP_PREFIX and optional DHCP_ROUTER from NetworkManager's lease.
request_dhcp() {
    local address dhcp_options

    if ! command -v "$NMCLI" >/dev/null 2>&1; then
        echo "    NetworkManager (nmcli) is required to request a DHCP lease."
        return 1
    fi
    if ! $NMCLI -t -f RUNNING general 2>/dev/null | grep -qx running; then
        echo "    NetworkManager is not running."
        return 1
    fi

    release_dhcp
    echo "  Requesting an IPv4 lease from the VPN server via NetworkManager..."
    if ! $NMCLI connection add type tun ifname "$VPN_IF" mode tap \
        con-name "$NM_CONNECTION" connection.autoconnect no \
        ipv4.method auto ipv4.never-default yes ipv6.method disabled >/dev/null; then
        echo "    Could not create the NetworkManager TAP profile."
        return 1
    fi

    if ! $NMCLI --wait 30 connection up id "$NM_CONNECTION" ifname "$VPN_IF" >/dev/null; then
        echo "    NetworkManager could not obtain a DHCP lease."
        release_dhcp
        return 1
    fi

    address=$($NMCLI -g IP4.ADDRESS device show "$VPN_IF" 2>/dev/null | head -1)
    DHCP_ROUTER=$($NMCLI -g IP4.GATEWAY device show "$VPN_IF" 2>/dev/null | head -1)
    if [ -z "$DHCP_ROUTER" ] || [ "$DHCP_ROUTER" = "--" ]; then
        dhcp_options=$($NMCLI -f DHCP4.OPTION device show "$VPN_IF" 2>/dev/null)
        DHCP_ROUTER=$(awk '
            {
                option=$0
                sub(/^[^:]*:[[:space:]]*/, "", option)
                separator=index(option, "=")
                if (!separator) next
                key=substr(option, 1, separator-1)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
                if (tolower(key) == "routers" || tolower(key) == "router") {
                    value=substr(option, separator+1)
                    sub(/,.*/, "", value)
                    gsub(/[[:space:]]/, "", value)
                    print value
                    exit
                }
            }
        ' <<< "$dhcp_options")
    fi
    if ! [[ "$address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([0-9]|[12][0-9]|3[0-2])$ ]]; then
        echo "    NetworkManager connected but did not report a valid IPv4 lease."
        release_dhcp
        return 1
    fi
    DHCP_IP=${address%/*}
    DHCP_PREFIX=${address#*/}
    [ "$DHCP_ROUTER" = "--" ] && DHCP_ROUTER=""
    echo "    DHCP lease: $address"
    if [ -n "$DHCP_ROUTER" ]; then
        echo "    DHCP gateway: $DHCP_ROUTER"
    else
        echo "    DHCP did not provide a gateway."
    fi
}

# Brings up the session on one TCP port; returns 0 only if frames flow
try_port() {
    local ip=$1 port=$2 status i rx1 tx1 rx2 tx2
    echo "  Trying $ip:$port (TCP)..."
    release_dhcp
    $VPNCMD localhost /client /cmd:AccountDisconnect vpngate >/dev/null 2>&1
    $VPNCMD localhost /client /cmd:AccountDelete vpngate >/dev/null 2>&1
    $VPNCMD localhost /client /cmd:AccountCreate vpngate /SERVER:"$ip:$port" /HUB:VPNGATE /USERNAME:vpn /NICNAME:VPN >/dev/null || return 1
    $VPNCMD localhost /client /cmd:AccountPasswordSet vpngate /PASSWORD:vpn /TYPE:standard >/dev/null || return 1
    $VPNCMD localhost /client /cmd:AccountConnect vpngate >/dev/null || return 1

    local established=false
    for i in $(seq 1 20); do
        status=$($VPNCMD localhost /client /cmd:AccountStatusGet vpngate 2>/dev/null | grep "Session Status")
        if echo "$status" | grep -q "Completed\|Session Established"; then
            established=true
            break
        fi
        if echo "$status" | grep -q "Failed\|Disconnected"; then
            break
        fi
        printf "\r    %ds/20s: %s" "$i" "$status"
        sleep 1
    done
    printf "\n"
    if [ "$established" = false ]; then
        echo "    Session not established on port $port."
        return 1
    fi

    rx1=$(cat "/sys/class/net/$VPN_IF/statistics/rx_packets" 2>/dev/null) || return 1
    tx1=$(cat "/sys/class/net/$VPN_IF/statistics/tx_packets" 2>/dev/null) || return 1
    request_dhcp || return 1
    sleep 2
    rx2=$(cat "/sys/class/net/$VPN_IF/statistics/rx_packets")
    tx2=$(cat "/sys/class/net/$VPN_IF/statistics/tx_packets")
    if [ "$rx2" -le "$rx1" ] && [ "$tx2" -le "$tx1" ]; then
        echo "    No frames flowing on port $port."
        return 1
    fi
    echo "    Session up on port $port, frames flowing (RX: $rx2, TX: $tx2)."
    return 0
}

# Tries ports in order; sets CONNECTED_PORT on success
try_ports() {
    local ip=$1 port
    shift
    for port in "$@"; do
        if try_port "$ip" "$port"; then
            CONNECTED_PORT=$port
            return 0
        fi
        $VPNCMD localhost /client /cmd:AccountDisconnect vpngate >/dev/null 2>&1
    done
    return 1
}

# Stage 1: TCP ports from the server's config (probed, then tried)
# Stage 2: standard SoftEther ports not already tried
find_port() {
    local ip=$1 exclude_port=${2:-} ep proto port p
    local tcp_ports=() udp_eps=() tried=() std=() s=()

    ovpn_endpoints "$ip"
    for ep in "${ENDPOINTS[@]}"; do
        proto=${ep%% *}
        port=${ep##* }
        if [[ $proto == tcp* ]]; then
            [ "$port" = "$exclude_port" ] || in_list "$port" "${tcp_ports[@]}" || tcp_ports+=("$port")
        else
            udp_eps+=("$ep")
        fi
    done
    echo "  Config endpoints: ${ENDPOINTS[*]:-none}"
    if [ ${#udp_eps[@]} -gt 0 ]; then
        echo "  UDP endpoints skipped (SoftEther needs TCP): ${udp_eps[*]}"
    fi

    if [ ${#tcp_ports[@]} -gt 0 ]; then
        echo "  Stage 1: TCP ports from the config"
        probe_ports "$ip" "${tcp_ports[@]}"
        s=("${OPEN_PORTS[@]}")
        [ ${#s[@]} -eq 0 ] && s=("${tcp_ports[@]}")
        tried+=("${tcp_ports[@]}")
        try_ports "$ip" "${s[@]}" && return 0
    fi

    for p in "${STANDARD_PORTS[@]}"; do
        [ "$p" = "$exclude_port" ] || in_list "$p" "${tried[@]}" || std+=("$p")
    done
    if [ ${#std[@]} -gt 0 ]; then
        echo "  Stage 2: standard SoftEther ports"
        probe_ports "$ip" "${std[@]}"
        s=("${OPEN_PORTS[@]}")
        [ ${#s[@]} -eq 0 ] && s=("${std[@]}")
        try_ports "$ip" "${s[@]}" && return 0
    fi

    return 1
}

connect_server() {
    local ip=$1 preferred_port=${2:-} pub="" ok=false i vpn_net route curl_result last_curl_error=""

    detect_lan || return 1
    ip link set "$VPN_IF" up 2>/dev/null
    CONNECTED_PORT=""

    if [ -n "$preferred_port" ]; then
        if ! try_ports "$ip" "$preferred_port"; then
            echo "  Previous port $preferred_port failed; trying other ports on the same server."
            find_port "$ip" "$preferred_port" || {
                echo "  No working TCP port found for $ip."
                return 1
            }
        fi
    elif ! find_port "$ip"; then
        echo "  No working TCP port found for $ip."
        return 1
    fi

    echo "  Setting up routing..."
    iptables -t nat -C POSTROUTING -o "$VPN_IF" -j MASQUERADE 2>/dev/null || \
        iptables -t nat -A POSTROUTING -o "$VPN_IF" -j MASQUERADE

    local via=${GATEWAY:+via $GATEWAY}
    ip route replace "$ip/32" $via dev "$LAN_IF" table $TABLE
    [ -n "$LAN_NET" ] && ip route replace "$LAN_NET" dev "$LAN_IF" table $TABLE
    vpn_net=$(ip -4 route show dev "$VPN_IF" scope link | head -1 | awk '{print $1}')
    if [ -z "$vpn_net" ]; then
        echo "  FAIL: Could not determine the VPN subnet from its DHCP address."
        return 1
    fi
    ip route replace "$vpn_net" dev "$VPN_IF" src "$DHCP_IP" table $TABLE || return 1
    if [ -z "$DHCP_ROUTER" ]; then
        echo "  FAIL: No VPN gateway was provided by DHCP."
        echo "    SoftEther's client NIC does not supply a gateway; the VPN server must advertise one."
        echo "    Try another VPNGate server or configure a gateway on the VPN server."
        return 1
    fi
    ip route replace default via "$DHCP_ROUTER" dev "$VPN_IF" table $TABLE || return 1
    ip rule add from all lookup $TABLE priority 100 2>/dev/null || \
        ip rule show | grep -Eq "^100:.*lookup $TABLE([[:space:]]|$)" || return 1

    echo "  Verifying internet through VPN..."
    for i in $(seq 1 10); do
        route=$(ip -4 route get 1.1.1.1 2>/dev/null | head -1)
        if [[ "$route" == *"dev $VPN_IF"* ]]; then
            if curl_result=$(curl -4 -fsS --interface "$VPN_IF" --max-time 5 https://ifconfig.me 2>&1); then
                pub=$curl_result
            else
                last_curl_error=$curl_result
                pub=""
            fi
        else
            pub=""
        fi
        if [ -n "$pub" ]; then
            ok=true
            break
        fi
        sleep 1
    done
    if [ "$ok" = false ]; then
        echo "  FAIL: Could not verify internet traffic through $VPN_IF."
        echo "    Route to 1.1.1.1: ${route:-unavailable}"
        echo "    VPN interface address:"
        ip -4 addr show dev "$VPN_IF" 2>/dev/null | sed 's/^/      /'
        if [ -n "$last_curl_error" ]; then
            echo "    Last HTTPS check error: $last_curl_error"
        fi
        return 1
    fi
    echo "  VPN public IP: $pub"
    return 0
}

vpn_healthy() {
    local status route
    status=$($VPNCMD localhost /client /cmd:AccountStatusGet vpngate 2>/dev/null | grep "Session Status")
    echo "$status" | grep -q "Completed\|Session Established" || return 1

    route=$(ip -4 route get 1.1.1.1 2>/dev/null | head -1)
    [[ "$route" == *"dev $VPN_IF"* ]] || return 1
    curl -4 -fsS --interface "$VPN_IF" --max-time 8 https://ifconfig.me >/dev/null 2>&1
}

monitor_connection() {
    local ip=$1 country=$2 port=$3 retry_delay=5
    trap 'echo; echo "Stopping monitor and disconnecting."; cleanup; exit 0' INT TERM

    echo "Monitoring $ip:$port. Press Ctrl+C to disconnect and exit."
    while true; do
        sleep 10
        if vpn_healthy; then
            continue
        fi

        echo "VPN connection or routed internet was lost."
        cleanup
        while true; do
            echo "  Reconnecting to $ip in ${retry_delay}s..."
            sleep "$retry_delay"
            if connect_server "$ip" "$port"; then
                port=$CONNECTED_PORT
                retry_delay=5
                echo "  Reconnected to $ip:$port ($country)."
                break
            fi
            echo "  Reconnection failed; cleaning up before retry."
            cleanup
            retry_delay=$((retry_delay * 2))
            [ "$retry_delay" -gt 60 ] && retry_delay=60
        done
    done
}

# ---------------------------------------------------------------------------
# Selection loop
# ---------------------------------------------------------------------------

PAGE=0
fetch_servers || exit 1

while true; do
    TOTAL=${#ALL_SERVERS[@]}
    START=$((PAGE * PAGE_SIZE))
    END=$((START + PAGE_SIZE))
    [ $END -gt $TOTAL ] && END=$TOTAL

    echo "Showing $((START+1))-$END of $TOTAL servers (page $((PAGE+1))) [sorted by: $SORT_MODE]"
    printf "%-4s %-16s %-30s %-12s %-8s %-10s %-8s %-7s %s\n" "#" "IP" "Host" "Speed" "Ping" "Uptime" "Country" "Proto" "Port"
    printf "%-4s %-16s %-30s %-12s %-8s %-10s %-8s %-7s %s\n" "---" "---------------" "------------------------------" "------------" "-------" "----------" "-------" "-----" "-----"

    for i in $(seq $START $((END-1))); do
        IFS='|' read -r host ip ping speed country uptime proto port <<< "${ALL_SERVERS[$i]}"
        printf "%-4d %-16s %-30s %-12s %-8s %-10s %-8s %-7s %s\n" \
            "$((i+1))" "$ip" "$host" "$(fmt_mbps "$speed")" "${ping}ms" "$(fmt_uptime "$uptime")" "$country" "$proto" "$port"
    done

    echo ""
    if [ $END -lt $TOTAL ]; then
        read -rp "Enter number to connect (n=next, r=refresh, s=sort, x=exit): " choice
    else
        read -rp "Enter number to connect (r=refresh, s=sort, x=exit): " choice
    fi

    case "$choice" in
        x|X) exit 0 ;;
        n|N) PAGE=$((PAGE + 1)); continue ;;
        r|R) fetch_servers || exit 1; PAGE=0; continue ;;
        s|S)
            case "$SORT_MODE" in
                uptime)  SORT_MODE="ping" ;;
                ping)    SORT_MODE="country" ;;
                country) SORT_MODE="uptime" ;;
            esac
            sort_servers
            PAGE=0
            continue
            ;;
    esac

    if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt $TOTAL ]; then
        echo "Invalid selection."
        continue
    fi

    IFS='|' read -r host ip ping speed country uptime proto port <<< "${ALL_SERVERS[$((choice-1))]}"
    echo "Connecting to $ip ($country, ping: ${ping}ms, listed: $proto $port)..."

    if ! connect_server "$ip"; then
        echo "  Connection failed. Cleaning up."
        cleanup
        echo ""
        continue
    fi

    echo ""
    echo "=== Connected ==="
    echo "  Server: $ip:$CONNECTED_PORT ($country)"
    echo "=== SoftEther Status ==="
    $VPNCMD localhost /client /cmd:AccountStatusGet vpngate 2>/dev/null | grep -E "Session Status|Latency|Server|Build"
    echo ""
    echo "=== Interface ==="
    ip -4 addr show "$VPN_IF" 2>/dev/null
    echo ""
    echo "=== Default Route (main table) ==="
    ip route show default
    echo ""
    echo "=== Quick Test ==="
    report_net
    echo ""
    echo "Connected. VPN IP: $DHCP_IP/$DHCP_PREFIX | Port: $CONNECTED_PORT | LAN ($LAN_NET) via $LAN_IF"
    monitor_connection "$ip" "$country" "$CONNECTED_PORT"
done
