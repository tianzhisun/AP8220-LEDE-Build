# WAN PPP IPv6 Auto-Derive Switch (`/etc/qwrt-v6.off`)

This firmware builds a minimal file-flag switch into `/lib/netifd/ppp6-up` right before the `AUTOIPV6` branch:

```sh
if [ "$PPP_IPPARAM" = wan ] && [ -f /etc/qwrt-v6.off ]; then exit 0; fi
```

## Scope & Semantics

- Only suppresses automatic `wan_6` (DHCPv6) derivation during PPP IPv6 callbacks when `PPP_IPPARAM=wan` and `/etc/qwrt-v6.off` exists (including a 0-byte empty file).
- When `PPP_IPPARAM=wan` derives `wan_6`, forces `"peerdns": 0` on the dynamic `wan_6` interface so ISP IPv6 DNS servers are not injected into `dnsmasq` `resolv.conf.auto` while preserving IPv4 PPPoE `peerdns` and non-`wan` PPP interfaces untouched.
- Preserves earlier PPP link-local status reporting (`proto_send_update`) and `/etc/ppp/ip-up.d/*` hooks.
- Does not globally disable IPv6, rewrite WAN UCI settings, bundle `/etc/qwrt-v6.off` into the image, or alter non-`wan` PPP interfaces.
- **Flag intent vs. live runtime state**:
  - Creating `/etc/qwrt-v6.off` takes effect on the **next** PPP IPv6 callback (`ppp6-up`) and does **not** disconnect an existing PPPoE session or tear down an already-active `wan_6` interface.
  - Removing `/etc/qwrt-v6.off` restores upstream default auto-derivation on the next PPP IPv6 callback (or manual `wan_6` recreation).

## Router CLI Operations

```sh
# Create flag (suppress automatic wan_6 on next PPP IPv6 callback; 0-byte file is valid)
touch /etc/qwrt-v6.off

# Remove flag (restore upstream default on next PPP IPv6 callback)
rm -f /etc/qwrt-v6.off

# Query flag intent (persistent file presence)
[ -f /etc/qwrt-v6.off ] && echo "flag=off (suppress auto wan_6)" || echo "flag=default (upstream AUTOIPV6)"

# Query live runtime state separately (do not confuse with flag presence)
ifstatus wan_6 2>/dev/null || echo "wan_6 not active"
```
