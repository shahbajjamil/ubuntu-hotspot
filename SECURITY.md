# Security Policy

## Reporting a Vulnerability

If you discover a security issue (such as privilege escalation, command injection, credential exposure, or unsafe firewall rules), please **do not** open a public issue with exploit details.

Instead, report it privately to the maintainers via GitHub Security Advisories (or private contact) with:
- A description of the vulnerability and affected component
- Steps to reproduce
- Any suggested remediation

## Security Design Principles in This Project
- Configuration containing `PASSWORD` is stored in `/etc/ubuntu-hotspot-wifi/config` with `0600` (`root:root`) permissions.
- Runtime `hostapd.conf` is generated with `0600` permissions in `/run/ubuntu-hotspot-wifi/`.
- Passwords are masked in `ubuntu-hotspot config show` and never written to application logs.
- Firewall rules are scoped to `ubuntu-hotspot-wifi` tags/tables; global firewall flushes (`iptables -F`) are never executed.
