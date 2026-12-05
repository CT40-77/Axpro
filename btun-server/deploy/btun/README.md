# Isolated BTUN server stack

This deployment runs the BTUN protocol server implemented in this source
tree. It does not install, invoke or require `proto-server`, a license token,
or any closed server component. Existing BHTTP and SSH_XHTTP production
services and their ports are not modified.

Listeners:

- BTUN TCP: `7300/tcp`
- BTUN UDP: `7300/udp`
- BTUN over BHTTP: `7080/tcp` -> `127.0.0.1:7300`
- BTUN over XHTTP: `7443/tcp` -> `127.0.0.1:7300`

The source includes optional Host-selection flags for an explicitly configured
shared TLS listener, but the default units in this deployment use the dedicated
`7443/tcp` listener only. They do not configure or enable sharing on port 443,
and contain no site-specific Host names. Sharing port 443 requires a deliberate
manual change to the TLS frontend and a review of existing Axpro routes.

The core creates `btun0`, authenticates users, assigns addresses from
`10.77.0.0/16`, and exchanges IPv4 packets with that interface. The routing
unit configures `10.77.0.1/16`, forwarding and NAT. Its WAN interface is
detected from the default IPv4 route; set `BTUN_WAN_INTERFACE` explicitly if
the host has more than one uplink.

Authentication defaults to the host's PAM `login` service. Alternatively,
set `BTUN_AUTH=file` and create `/etc/btun/users` (mode `0600`) with one
`username:password` entry per line. `BTUN_AUTH=allow` exists only for isolated
testing and disables authentication.

Build all three binaries and stage the dedicated units on the target host:

```sh
./build-stack.sh
sudo ./deploy/btun/install.sh
sudoedit /etc/btun/server.env
```

The install script stages files but does not enable or start services. Review
ports and network settings before enabling the desired units.

XHTTP expects the existing certificate paths
`/etc/bilola/tls/fullchain.pem` and `/etc/bilola/tls/privkey.pem`. Change the
dedicated unit if the certificate is elsewhere.

Suggested app profiles:

- TCP: server port `7300`, protocol `TCP`.
- UDP: server port `7300`, protocol `UDP`.
- BHTTP: server port `7080`, protocol `BHTTP`.
- XHTTP: server port `7300`, protocol `XHTTP`, proxy port `7443`, and an SNI
  covered by the configured certificate.
- A public TLS endpoint on `443` requires an explicitly configured compatible
  frontend and Host routing; it is not part of the default BTUN deployment.
Useful checks:

```sh
systemctl status btun-protocol btun-routing btun-bhttp btun-xhttp
journalctl -u btun-protocol -f
cat /var/lib/btun/stats.json
```

Use the application profiles above for an end-to-end test from an authorized
client. Server unit tests use a fake TUN device and do not validate public
firewall, NAT, CDN or VPS routing behavior.
