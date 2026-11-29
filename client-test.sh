#!/bin/bash
# client-test.sh: runs on the CLIENT (any Linux host with iperf3 >= 3.7) against the
# server that runs server-capture.sh. Sends fixed packet rates, each for 10 s, and saves
# iperf3's JSON (client view + server view via --get-server-output) and the client NIC's
# tx counters, so that "packets sent" can be compared with "packets the server saw".
# Usage: bash client-test.sh TARGET_IP [OUT_DIR]
set -u
T=${1:?usage: client-test.sh TARGET_IP [OUT_DIR]}
OUT=${2:-$(mktemp -d /tmp/udp-client.XXXXXX)}
mkdir -p "$OUT" && cd "$OUT" || exit 1
IF=$(ip -o route get "$T" | sed -n 's/.* dev \([^ ]*\).*/\1/p')

# label | iperf3 options. Packet rate = bitrate / (8 * payload). 9 tests: keep in step
# with the server's test count.
TESTS=(
  "01-udp-in-500pps-1200B|-u -l 1200 -b 4.8M"
  "02-udp-in-1000pps-1200B|-u -l 1200 -b 9.6M"
  "03-udp-in-1500pps-1200B|-u -l 1200 -b 14.4M"
  "04-udp-in-2000pps-1200B|-u -l 1200 -b 19.2M"
  "05-udp-in-3000pps-1200B|-u -l 1200 -b 28.8M"
  "06-udp-in-5000pps-1200B|-u -l 1200 -b 48M"
  "07-udp-in-3000pps-200B|-u -l 200 -b 4.8M"
  "08-udp-out-5000pps-1200B|-u -l 1200 -b 48M -R"
  "09-tcp-in|"
)

{
  echo "## date (UTC, client clock)"; date -u +%FT%T.%NZ
  timedatectl show 2>&1 | grep -E 'NTP|Synchronized'
  uname -a; iperf3 --version
  echo "## route to $T"; ip route get "$T"
  echo "## path"; tracepath -n -m 20 "$T" 2>&1
} > 00-client-environment.txt 2>&1

for t in "${TESTS[@]}"; do
  label=${t%%|*}; opts=${t#*|}
  sleep 5   # give the server time to start its next one-off iperf3
  { date -u +%FT%T.%NZ; ip -s link show dev "$IF"; } > "$label-client-before.txt"
  # Retry while the server is not listening yet (it starts one iperf3 per test).
  for try in $(seq 1 20); do
    # shellcheck disable=SC2086  # opts must split into separate iperf3 arguments
    iperf3 -c "$T" -p 5201 -t 10 -J --get-server-output $opts > "$label.json" 2> "$label.err"
    rc=$?
    grep -q 'unable to connect' "$label.json" || break
    echo "$label: server not ready (try $try), retry in 3 s"; sleep 3
  done
  { date -u +%FT%T.%NZ; ip -s link show dev "$IF"; } > "$label-client-after.txt"
  echo "$label done (exit $rc)"
done
sha256sum ./* > SHA256SUMS
echo "client results: $OUT"
