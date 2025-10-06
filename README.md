# pibound

**pibound** is a universal, minimal, and user-friendly firewall script designed for Linux and BSD hosts running DNS services like Pi-hole and Unbound. It enables secure, tight control over inbound and outbound traffic, especially focusing on DNS privacy with options for DNS-over-TLS (DoT) and DNS-over-HTTPS (DoH).

This firewall script is the complementary firewall configuration for the Pi-hole and Unbound setup guide shown in the [Martian Defense notebook](https://book.martiandefense.org/digital-privacy/privacy-focused-dns-configuration-guides/private-and-secure-dns-with-pi-hole-and-unbound)


---

## Features

- Minimal and secure: Default deny policy, only allow essential traffic
- User interactive prompts for custom configuration:
  - LAN CIDR auto-detection or manual input
  - Enable or disable DNS-over-TLS (port 853)
  - Enable or disable DNS-over-HTTPS (port 443)
  - Enable or disable SSH access (custom port support)
  - Enable or disable outbound HTTP/HTTPS traffic for system updates
  - Optionally save firewall rules persistently across reboots
- Supports multiple firewall backends:
  - `iptables` (common on Linux)
  - `nftables` (modern Linux)
  - `pf` (FreeBSD, OpenBSD, NetBSD)
- Logging of dropped packets (optional, with rate-limiting)
- Clear instructions and fallbacks for BSD PF users

While many firewall scripts exist, pibound is unique in providing:

- Automatic detection and configuration of the LAN subnet
- Interactive setup for encryption-focused DNS traffic (DoT/DoH)
- Built-in persistence saving customized to common Linux/BSD tools
- Multi-backend support in a single script
- Easy to understand and customize prompts without editing the script

---

## Usage

1. Download or clone the `pibound` script.

2. Run as root or with sudo privileges:

   ```
   sudo ./pibound.sh
   ```

3. Follow the interactive prompts to set your network details and preferences.

4. The script applies firewall rules immediately and offers to save them for persistence across reboots.

---

## Requirements

- Bash shell
- Root privileges
- Supported firewall backend on the system:
  - iptables
  - nftables
  - pf (BSD-based systems)

---

## Installation
### One-liner: 
```
git clone https://github.com/Martian1337/pibound.git && cd pibound && chmod +x pibound.sh && sudo ./pibound.sh
```

### Steps:

Clone or download the script:

```
git clone https://github.com/Martian1337/pibound.git
cd pibound
```

Make executable:

```
chmod +x pibound.sh
```

Run:

```
sudo ./pibound.sh
```
---

### DNS upstream note
Opening ports for DoT/DoH in the firewall does not configure Unbound or Pi-hole to use encrypted upstreams; it only permits the traffic. Unbound must be configured with upstream resolvers that support DoT or DoH, or run in fully recursive mode without DoT. This script does not prompt for or set upstream DNS IPs.

Configure Unbound for DoT
Add a forward-zone to `unbound.conf` to use upstream DoT resolvers. Replace the IPs and auth names as desired.

```text
forward-zone:
  name: "."
  forward-tls-upstream: yes
  forward-addr: 1.1.1.1@853#cloudflare-dns.com
  forward-addr: 1.0.0.1@853#cloudflare-dns.com
  forward-addr: 9.9.9.9@853#dns.quad9.net
```
- Ensure outbound TCP 853 is allowed (answer “yes” to the DoT prompt in pibound).

- If also allowing DoH for other tools, ensure outbound TCP/UDP 443 is allowed.

- If Pi-hole points to Unbound on localhost, no additional firewall changes are needed for local Unbound queries.

### Configure Unbound for DoH (optional)
If Unbound was built with HTTP/2 support and DoH is desired for inbound or upstream scenarios, consult Unbound’s documentation and enable the HTTPS listener and certificates. Example inbound DoH listener:

```text
server:
  interface: 127.0.0.1@443
  tls-service-key: "/path/to/key.pem"
  tls-service-pem: "/path/to/cert.pem"
```

This enables Unbound to receive DoH queries on the specified interface/port. The firewall must allow inbound 443 from the appropriate sources if exposing beyond localhost.

### Recursive vs. forwarding mode
- Recursive mode: Unbound queries root and authoritative servers directly (plaintext to most authorities). DoT is not used in this mode.

- Forwarding mode with DoT: Unbound forwards all queries to chosen DoT-capable upstream resolvers, encrypting traffic between Unbound and those resolvers.
