#!/usr/bin/env bash

set -xe

# Enable ip forwarding and nat
sysctl -w net.ipv4.ip_forward=1

# Make forwarding persistent. Not in /etc/sysctl.conf: Ubuntu 26.04 does not have this file. The name must sort after
# 60-gce-network-security.conf of the image, which sets ip_forward to 0.
echo net.ipv4.ip_forward=1 >/etc/sysctl.d/99-nat-gateway.conf

# Configure ip_conntrack
# hashsize = nf_conntrack_max / 8
modprobe ip_conntrack hashsize=2097152
echo "262144" >/sys/module/nf_conntrack/parameters/hashsize

# Increase conntrack table
sysctl -w net.netfilter.nf_conntrack_max=2097152
echo net.netfilter.nf_conntrack_max=2097152 >>/etc/sysctl.d/99-nat-gateway.conf

interface=$(ip ro show default | awk '{print $5}')

# The gve driver merges received packets in hardware by default since Ubuntu kernel 7.0.0-1017 (7.0.0-1016 on 26.04).
# When the gateway forwards a merged packet, it leaves with a wrong TCP checksum and the receiver drops it: TCP
# connects, but TLS hangs. Turn the merging off before the NAT rule lets traffic through.
# Remove this when the kernel has "gve: fix checksum state and gso_segs of HW-GRO packets" and HTTPS of the nodes works
# through a new gateway without it, see
# https://github.com/GoogleCloudPlatform/compute-virtual-ethernet-linux/issues/103
ethtool -K "$interface" rx-gro-hw off ||
  echo "WARNING: could not turn off rx-gro-hw on $interface, forwarded traffic can be lost" >&2

iptables -t nat -A POSTROUTING -o "$interface" -j MASQUERADE
%{ if length(sysctl) > 0 ~}

# Extra settings, after the NAT rule: a wrong one must not stop the script
cat >>/etc/sysctl.d/99-nat-gateway.conf <<'EOM'
%{ for name, value in sysctl ~}
${name}=${value}
%{ endfor ~}
EOM
sysctl -p /etc/sysctl.d/99-nat-gateway.conf || echo "WARNING: not all settings from var.sysctl are applied" >&2
%{ endif ~}

# The driver drops the link for a moment after ethtool returns, and the instance can lose its DHCP lease and default
# route. Wait for the route: without network apt fails and stops the script.
sleep 2
for _ in {1..30}; do
  ip route show default | grep -q . && break
  sleep 1
done
ip route show default | grep -q . || echo "WARNING: no default route, apt can fail" >&2

apt update

apt install -y conntrack

# Install nginx for instance http health check
apt install -y nginx

ENABLE_SQUID="${squid_enabled}"

if [[ "$ENABLE_SQUID" == "true" ]]; then
  apt install -y squid

  cat - >/etc/squid/squid.conf <<'EOM'
${file("${squid_config == "" ? "${format("%s/config/squid.conf", module_path)}" : squid_config}")}
EOM

  systemctl reload squid
fi

# Install debug utils
ENABLE_DEBUG_UTILS="${debug_utils_enabled}"

if [[ "$ENABLE_DEBUG_UTILS" == "true" ]]; then
  apt install -y bind9-dnsutils traceroute
fi

ENABLE_OPS_AGENT="${ops_agent_enabled}"
if [[ "$ENABLE_OPS_AGENT" == "true" ]]; then
  curl -sSO https://dl.google.com/cloudagents/add-google-cloud-ops-agent-repo.sh
  bash add-google-cloud-ops-agent-repo.sh --also-install
fi

# Install node_exporter
ENABLE_NODE_EXPORTER="${node_exporter_enabled}"

if [[ "$ENABLE_NODE_EXPORTER" == "true" ]]; then
  curl -sSL https://github.com/prometheus/node_exporter/releases/download/v${node_exporter_version}/node_exporter-${node_exporter_version}.linux-$(dpkg --print-architecture).tar.gz |
    tar -xz -C /usr/local/bin/ --strip-components=1 --wildcards "node_exporter-*/node_exporter"
  cat - >/etc/systemd/system/node_exporter.service <<EOM
[Unit]
Description=Prometheus Node Exporter
After=network.target

[Service]
User=root
Group=root
Type=simple
ExecStart=/usr/local/bin/node_exporter --collector.systemd
Restart=always

[Install]
WantedBy=multi-user.target
EOM
  systemctl daemon-reload
  systemctl enable node_exporter
  systemctl start node_exporter
fi
%{ if sing_box_config != "" ~}

# Install sing-box. It is the last step and it runs in a subshell: whatever fails here, the gateway, the health check
# and the exporter above keep working. If the new sing-box does not start, the previous one comes back, or it is
# removed if there was none.
# (set +e around it, because "( set -e; ... ) || ..." would ignore errors inside the subshell.)
set +e
(
  set -euo pipefail
  arch=$(dpkg --print-architecture)
  case "$arch" in
%{ for arch, sha256 in sing_box_sha256 ~}
    ${arch}) sha256="${sha256}" ;;
%{ endfor ~}
    *) echo "sing-box: no sha256 for $arch" >&2; exit 1 ;;
  esac
  tmp=$(mktemp -d /var/tmp/sing-box.XXXXXX)
  files=(/usr/local/bin/sing-box /etc/sing-box/config.json /etc/systemd/system/sing-box.service)
  installing=""
  works=""
  # Bring back what was there before: a saved file, or no file
  restore() {
    failed=0
    for file in "$${files[@]}"; do
      if [[ -e "$tmp/old/$(basename "$file")" ]]; then
        cp -a --remove-destination "$tmp/old/$(basename "$file")" "$file" || failed=1
      else
        rm -f "$file" || failed=1
      fi
    done
    systemctl daemon-reload
    return "$failed"
  }
  cleanup() {
    status=$?
    set +e
    if [[ -n "$installing" && -z "$works" ]]; then
      [[ "$status" != 0 ]] || status=1
      echo "sing-box: the new one does not start, restoring the files that were here before" >&2
      [[ -e "$tmp/old/sing-box.service" ]] || systemctl disable --now sing-box
      if ! restore; then
        echo "sing-box: not all files are restored, the copies are in $tmp/old" >&2
        exit "$status"
      fi
      [[ ! -e "$tmp/old/sing-box.service" ]] || systemctl restart sing-box
    fi
    rm -rf "$tmp"
    exit "$status"
  }
  trap cleanup EXIT

  bin=/usr/local/bin/sing-box
  installed=$("$bin" version 2>/dev/null | sed -n 's/^sing-box version //p' || true)
  if [[ "$installed" != "${sing_box_version}" ]]; then
    curl -fsSL --connect-timeout 10 --max-time 120 --retry 5 --retry-all-errors --retry-max-time 300 -o "$tmp/sing-box.tar.gz" \
      "https://github.com/SagerNet/sing-box/releases/download/v${sing_box_version}/sing-box-${sing_box_version}-linux-$arch.tar.gz"
    echo "$sha256  $tmp/sing-box.tar.gz" | sha256sum -c -
    tar -xzf "$tmp/sing-box.tar.gz" -C "$tmp" --strip-components=1
    bin="$tmp/sing-box"
  fi

  cat >"$tmp/config.json" <<'SING_BOX_CONFIG'
${chomp(sing_box_config)}
SING_BOX_CONFIG
  "$bin" check -c "$tmp/config.json"

  cat >"$tmp/sing-box.service" <<'SING_BOX_UNIT'
[Unit]
Description=sing-box
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/bin/sing-box run --disable-color -c /etc/sing-box/config.json
Restart=on-failure
RestartSec=5
DynamicUser=yes
# NAT comes first on this machine
CPUWeight=10
CPUQuota=50%
MemoryMax=512M
OOMScoreAdjust=1000
TasksMax=256
LimitNOFILE=65536
# second barrier next to the rules in config.json, in both directions: no metadata server (it gives out a token of the
# service account) and no private addresses
IPAddressAllow=127.0.0.0/8 ::1/128
IPAddressDeny=10.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 fc00::/7 fe80::/10
CapabilityBoundingSet=
AmbientCapabilities=
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_NETLINK AF_UNIX
SystemCallFilter=@system-service

[Install]
WantedBy=multi-user.target
SING_BOX_UNIT

  mkdir "$tmp/old"
  for file in "$${files[@]}"; do
    [[ ! -e "$file" ]] || cp -a "$file" "$tmp/old/"
  done
  installing=1
  [[ "$bin" == /usr/local/bin/sing-box ]] || install -m 0755 "$bin" /usr/local/bin/sing-box
  install -d -m 0755 /etc/sing-box
  install -m 0644 "$tmp/config.json" /etc/sing-box/config.json
  install -m 0644 "$tmp/sing-box.service" /etc/systemd/system/sing-box.service
  systemctl daemon-reload
  systemctl enable sing-box
  systemctl restart sing-box
  sleep 3
  systemctl is-active sing-box
  works=1
)
sing_box_status=$?
set -e
if [[ "$sing_box_status" != 0 ]]; then
  echo "WARNING: sing-box is not installed or not updated, the gateway works without it" >&2
fi
%{ endif ~}
