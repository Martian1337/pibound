#!/usr/bin/env bash

# pibound.sh
# Universal minimal firewall script with user prompts for DNS, SSH, HTTP/HTTPS and option to save firewall rules persistently across reboots.

set -euo pipefail

banner() {
    echo "=================================================================="
    echo "$1"
    echo "=================================================================="
}

# Convert IP+prefix (e.g., 192.168.1.23/24) to network CIDR (192.168.1.0/24)
cidr_to_network() {
    local ip_cidr=$1
    local ip=${ip_cidr%/*}
    local prefix=${ip_cidr#*/}

    IFS=. read -r i1 i2 i3 i4 <<< "$ip"
    ipbin=$(printf '%08b%08b%08b%08b\n' "$i1" "$i2" "$i3" "$i4")
    netbin=${ipbin:0:$prefix}$(printf '0%.0s' $(seq $((32 - prefix))))

    echo -n "$netbin" | grep -o '........' | \
    while read -r octet; do printf '%d.' "$((2#$octet))"; done | sed 's/\.$//'
    echo "/$prefix"
}

# Detect LAN CIDR from first active IPv4 (Linux)
detect_lan_cidr() {
    local raw_cidr
    raw_cidr=$(ip -o -4 addr show scope global up | awk '{print $4; exit}')
    if [[ -n "$raw_cidr" ]]; then
        local net_ip
        net_ip=$(cidr_to_network "$raw_cidr")
        echo "${net_ip}${raw_cidr##*/}"
        return
    fi
    if command -v nmcli >/dev/null 2>&1; then
        raw_cidr=$(nmcli -g IP4.ADDRESS device show | grep -m1 -v '^$')
        if [[ -n "$raw_cidr" ]]; then
            local net_ip
            net_ip=$(cidr_to_network "$raw_cidr")
            echo "${net_ip}${raw_cidr##*/}"
            return
        fi
    fi
    echo ""
}

prompt_lan_cidr() {
    while true; do
        read -rp "Press 'a' to auto-detect LAN CIDR or enter LAN CIDR manually (e.g. 192.168.1.0/24): " lan_input
        if [[ "$lan_input" == "a" ]]; then
            detected_cidr=$(detect_lan_cidr)
            if [[ -n "$detected_cidr" ]]; then
                echo "Auto-detected LAN CIDR: $detected_cidr"
                LAN_CIDR=$detected_cidr
                break
            else
                echo "Failed to auto-detect LAN CIDR, please enter manually."
            fi
        elif [[ "$lan_input" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$ ]]; then
            LAN_CIDR=$lan_input
            break
        else
            echo "Invalid input. Please enter 'a' to auto-detect or a valid CIDR."
        fi
    done
}

prompt_yes_no() {
    while true; do
        read -rp "$1 (y/n): " yn
        case $yn in
            [Yy]*) echo "yes"; return;;
            [Nn]*) echo "no"; return;;
            *) echo "Please answer y or n.";;
        esac
    done
}

prompt_ssh_port() {
    while true; do
        read -rp "Enter SSH port number (default 22): " port
        if [[ -z "$port" ]]; then
            echo 22
            return
        elif [[ "$port" =~ ^[0-9]+$ ]] && (( port > 0 && port < 65536 )); then
            echo "$port"
            return
        else
            echo "Invalid port. Please enter a number between 1 and 65535."
        fi
    done
}

prompt_persist_rules() {
    # Ask user if firewall rules should be saved persistently
    while true; do
        read -rp "Save firewall rules to persist after reboot? (y/n): " yn
        case $yn in
            [Yy]*) echo "yes"; return;;
            [Nn]*) echo "no"; return;;
            *) echo "Please answer y or n.";;
        esac
    done
}

# Prompt for configuration values:
prompt_lan_cidr
enable_dot=$(prompt_yes_no "Enable DNS-over-TLS (DoT) outbound on port 853?")
enable_doh=$(prompt_yes_no "Enable DNS-over-HTTPS (DoH) outbound on port 443?")
enable_ssh=$(prompt_yes_no "Enable SSH access?")
if [[ "$enable_ssh" == "yes" ]]; then
    SSH_PORT=$(prompt_ssh_port)
else
    SSH_PORT=0
fi
enable_http=$(prompt_yes_no "Allow outbound HTTP traffic (port 80)?")
enable_https=$(prompt_yes_no "Allow outbound HTTPS traffic (port 443)?")
save_persist=$(prompt_persist_rules)

ENABLE_LOGGING=true
ALLOW_ICMP=false

banner "Using LAN CIDR: $LAN_CIDR"
banner "DoT enabled: $enable_dot"
banner "DoH enabled: $enable_doh"
banner "SSH enabled: $enable_ssh on port $SSH_PORT"
banner "HTTP outbound allowed: $enable_http"
banner "HTTPS outbound allowed: $enable_https"
banner "Persist firewall rules after reboot: $save_persist"

detect_firewall() {
    if command -v iptables >/dev/null 2>&1; then
        echo "iptables"
    elif command -v nft >/dev/null 2>&1; then
        echo "nftables"
    elif uname | grep -q BSD; then
        echo "pf"
    else
        echo "unsupported"
    fi
}

FW_TYPE=$(detect_firewall)
banner "Detected firewall type: $FW_TYPE"

case "$FW_TYPE" in
    iptables)
        banner "Configuring iptables"
        iptables -F
        iptables -X
        iptables -t nat -F
        iptables -t nat -X
        iptables -t mangle -F
        iptables -t mangle -X

        iptables -P INPUT DROP
        iptables -P FORWARD DROP
        iptables -P OUTPUT DROP

        iptables -A INPUT -i lo -j ACCEPT
        iptables -A OUTPUT -o lo -j ACCEPT

        iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        iptables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

        iptables -A INPUT -m conntrack --ctstate INVALID -j DROP

        iptables -A INPUT -p udp -s "$LAN_CIDR" --dport 53 -j ACCEPT
        iptables -A INPUT -p tcp -s "$LAN_CIDR" --dport 53 -j ACCEPT

        iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
        iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT

        [[ "$enable_dot" == "yes" ]] && iptables -A OUTPUT -p tcp --dport 853 -j ACCEPT

        if [[ "$enable_doh" == "yes" ]]; then
            iptables -A OUTPUT -p tcp --dport 443 -j ACCEPT
            iptables -A OUTPUT -p udp --dport 443 -j ACCEPT
        fi

        [[ "$enable_http" == "yes" ]] && iptables -A OUTPUT -p tcp --dport 80 -j ACCEPT

        [[ "$enable_https" == "yes" ]] && iptables -A OUTPUT -p tcp --dport 443 -j ACCEPT

        if [[ "$enable_ssh" == "yes" && "$SSH_PORT" -gt 0 ]]; then
            iptables -A INPUT -p tcp -s "$LAN_CIDR" --dport "$SSH_PORT" -m conntrack --ctstate NEW -j ACCEPT
            iptables -A OUTPUT -p tcp --sport "$SSH_PORT" -m conntrack --ctstate ESTABLISHED -j ACCEPT
        fi

        [[ "$ALLOW_ICMP" == true ]] && iptables -A INPUT -p icmp --icmp-type echo-request -j ACCEPT || iptables -A INPUT -p icmp --icmp-type echo-request -j DROP

        if [[ "$ENABLE_LOGGING" == true ]]; then
            iptables -N LOGGING
            iptables -A LOGGING -m limit --limit 5/min --limit-burst 10 -j LOG --log-prefix "[FW-DROP] " --log-level 4
            iptables -A LOGGING -j DROP
            iptables -A INPUT -j LOGGING
            iptables -A OUTPUT -j LOGGING
        fi

        if [[ "$save_persist" == "yes" ]]; then
            banner "Saving iptables rules for persistence"
            if command -v netfilter-persistent >/dev/null 2>&1; then
                netfilter-persistent save
            elif command -v service >/dev/null 2>&1 && service iptables save >/dev/null 2>&1; then
                service iptables save
            else
                IPTABLES_RULES_PATH="/etc/iptables.rules"
                iptables-save > "$IPTABLES_RULES_PATH"
                echo "Saved iptables rules to $IPTABLES_RULES_PATH"
                echo "Create system service to restore rules from this file on boot."
            fi
        fi
        ;;

    nftables)
        banner "Configuring nftables"
        cat <<EOF > /etc/nftables.conf
table inet filter {
    chain input {
        type filter hook input priority 0; policy drop;

        iif "lo" accept
        ct state established,related accept
        ct state invalid drop

        ip saddr $LAN_CIDR udp dport 53 accept
        ip saddr $LAN_CIDR tcp dport 53 accept

        $( [[ "$enable_ssh" == "yes" ]] && echo "ip saddr $LAN_CIDR tcp dport $SSH_PORT accept" )

        $( [[ "$ALLOW_ICMP" == true ]] && echo "icmp type echo-request accept" )

        $( [[ "$ENABLE_LOGGING" == true ]] && echo "limit rate 5/minute log prefix \"FW-DROP \"" )
    }
    chain output {
        type filter hook output priority 0; policy drop;

        oif "lo" accept
        ct state established,related accept

        udp dport 53 accept
        tcp dport 53 accept

        $( [[ "$enable_dot" == "yes" ]] && echo "tcp dport 853 accept" )

        $( [[ "$enable_doh" == "yes" ]] && echo "tcp dport 443 accept" )
        $( [[ "$enable_doh" == "yes" ]] && echo "udp dport 443 accept" )

        $( [[ "$enable_http" == "yes" ]] && echo "tcp dport 80 accept" )
        $( [[ "$enable_https" == "yes" ]] && echo "tcp dport 443 accept" )

        $( [[ "$ENABLE_LOGGING" == true ]] && echo "limit rate 5/minute log prefix \"FW-DROP \"" )
    }
}
EOF
        nft -f /etc/nftables.conf
        systemctl enable nftables
        systemctl restart nftables

        if [[ "$save_persist" == "yes" ]]; then
            banner "nftables rules saved in /etc/nftables.conf and systemd enabled"
        else
            banner "nftables rules applied but not saved persistently"
        fi
        ;;

    pf)
        banner "Detected BSD PF. Please add these rules to /etc/pf.conf and reload using 'pfctl -f /etc/pf.conf'"
        cat <<EOF
# Minimal PF configuration

lan_if = "em0"  # Adjust accordingly
lan_net = "$LAN_CIDR"

block in all
pass in quick on lo0
pass out quick on lo0

pass in on \$lan_if proto { udp tcp } from \$lan_net to any port 53
pass out on \$lan_if proto { udp tcp } to any port 53

$( [[ "$enable_ssh" == "yes" ]] && echo "pass in on \$lan_if proto tcp from \$lan_net to any port $SSH_PORT" )
$( [[ "$enable_ssh" == "yes" ]] && echo "pass out on \$lan_if proto tcp from any to any port $SSH_PORT" )

$( [[ "$ALLOW_ICMP" == true ]] && echo "pass in inet proto icmp icmp-type 8" )

$( [[ "$enable_http" == "yes" ]] && echo "pass out proto tcp to any port 80" )
$( [[ "$enable_https" == "yes" ]] && echo "pass out proto tcp to any port 443" )

pass in proto tcp from any to any flags S/SA keep state
pass out proto tcp from any to any flags S/SA keep state
EOF
        ;;

    unsupported)
        banner "No supported firewall detected on this system. Please install iptables, nftables, or PF."
        ;;
esac

banner "Firewall setup complete."
