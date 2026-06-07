#!/bin/bash
set -e

# Receives a comma-separated list of allowed outbound domains as $1.
# Blocks all other outbound traffic with iptables.
# Must run as root (called via: docker exec -u root).

ALLOWED_DOMAINS="${1:-}"

if [ -z "$ALLOWED_DOMAINS" ]; then
    echo "setup_firewall: no domains provided, skipping."
    exit 0
fi

echo "Configuring container firewall..."

# Flush OUTPUT chain so this is idempotent on container restart
iptables  -F OUTPUT
ip6tables -F OUTPUT 2>/dev/null || true

# Always allow loopback
iptables  -A OUTPUT -o lo -j ACCEPT
ip6tables -A OUTPUT -o lo -j ACCEPT 2>/dev/null || true

# Allow responses to connections we initiated
iptables  -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
ip6tables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true

# Allow DNS so domain names can be resolved at runtime
iptables  -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables  -A OUTPUT -p tcp --dport 53 -j ACCEPT
ip6tables -A OUTPUT -p udp --dport 53 -j ACCEPT 2>/dev/null || true
ip6tables -A OUTPUT -p tcp --dport 53 -j ACCEPT 2>/dev/null || true

# Resolve each whitelisted domain and allow its IPs
IFS=',' read -ra DOMAINS <<< "$ALLOWED_DOMAINS"
for domain in "${DOMAINS[@]}"; do
    domain="$(echo "$domain" | tr -d '[:space:]')"
    [ -z "$domain" ] && continue
    echo "  Allowing: $domain"
    while IFS= read -r ip; do
        [ -z "$ip" ] && continue
        iptables -A OUTPUT -d "$ip" -j ACCEPT
    done < <(getent ahostsv4 "$domain" 2>/dev/null | awk '{print $1}' | sort -u || true)
    while IFS= read -r ip; do
        [ -z "$ip" ] && continue
        ip6tables -A OUTPUT -d "$ip" -j ACCEPT 2>/dev/null || true
    done < <(getent ahostsv6 "$domain" 2>/dev/null | awk '{print $1}' | sort -u || true)
done

# Drop everything else outbound
iptables  -A OUTPUT -j DROP
ip6tables -A OUTPUT -j DROP 2>/dev/null || true

echo "Firewall active."
