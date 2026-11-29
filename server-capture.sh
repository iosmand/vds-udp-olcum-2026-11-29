#!/bin/bash
# server-capture.sh: runs ON THE SERVER under test (Verisunucu VDS 89.251.18.56).
# Records the server's own view of inbound traffic while client-test.sh runs the tests:
#   - the environment (OS, virtualisation, NIC, addresses, firewall state, clock sync),
#   - kernel counters before and after each test (NIC rx/drops, UDP errors, softnet drops),
#   - iperf3's own server-side report per test (JSON).
# Nothing is changed on the host: read-only commands, one iperf3 server on tcp/udp 5201
# that exits after each test (-1). sudo is used once, only to print the firewall rules.
# Usage: bash server-capture.sh [number_of_tests]   (must match client-test.sh, default 9)
set -u
N=${1:-9}
IF=$(ip -o route get 1.1.1.1 | sed -n 's/.* dev \([^ ]*\).*/\1/p')
OUT="$HOME/udp-evidence-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$OUT" && cd "$OUT" || exit 1
PATH="$PATH:/usr/sbin:/sbin"

{
  echo "## date (UTC, server clock)"; date -u +%FT%T.%NZ
  echo "## clock sync"; timedatectl show 2>&1 | grep -E 'NTP|Synchronized|Timezone'
  echo "## host"; hostnamectl 2>&1; uname -a; grep PRETTY /etc/os-release
  echo "## virtualisation"; systemd-detect-virt 2>&1
  echo "## cpu / memory"; nproc; grep -m1 'model name' /proc/cpuinfo; free -m
  echo "## interface used for the default route: $IF"
  ip -br addr; ip route; ip -6 route
  echo "## NIC driver"; ethtool -i "$IF" 2>&1
  echo "## NIC ring/offload"; ethtool -g "$IF" 2>&1; ethtool -k "$IF" 2>&1 | grep -E 'receive-offload|scatter'
  echo "## kernel network buffers"; sysctl net.core.rmem_max net.core.rmem_default net.core.netdev_max_backlog net.ipv4.udp_mem 2>&1
  echo "## listening UDP/TCP sockets"; ss -Hulpn 2>&1; ss -Htlpn 2>&1
  echo "## firewall on the server (sudo)"
  systemctl is-active nftables 2>&1
  sudo nft list ruleset 2>&1 || echo "nft list failed"
  sudo iptables-save 2>&1 | head -50 || true
  echo "## iperf3"; iperf3 --version
} > 00-environment.txt 2>&1

snap() {
  {
    echo "## $1 $(date -u +%FT%T.%NZ)"
    echo "## /proc/net/dev"; cat /proc/net/dev
    echo "## ip -s -s link $IF"; ip -s -s link show dev "$IF"
    echo "## ethtool -S $IF"; ethtool -S "$IF" 2>&1
    echo "## /proc/net/snmp"; cat /proc/net/snmp
    echo "## /proc/net/softnet_stat (col2 = backlog drops)"; cat /proc/net/softnet_stat
    echo "## /proc/loadavg"; cat /proc/loadavg
  } > "snap-$1.txt" 2>&1
}

echo "idle baseline: 30 s (background traffic rate)" >&2
snap idle-start; sleep 30; snap idle-end

for i in $(seq -w 1 "$N"); do
  echo "test $i/$N: waiting for the client (start client-test.sh on the client now)" >&2
  snap "$i-before"
  iperf3 -s -1 -J -p 5201 > "test-$i-server.json" 2> "test-$i-server.err"
  sleep 2
  snap "$i-after"
done

sha256sum ./* > SHA256SUMS
cd .. && tar czf "$OUT.tar.gz" "$(basename "$OUT")"
echo "DONE: $OUT.tar.gz"
sha256sum "$OUT.tar.gz"
