#!/usr/bin/env python3
"""analyze.py: compares, per test, what the client sent with what the server saw.

Usage: python3 analyze.py SERVER_DIR CLIENT_DIR
SERVER_DIR = the unpacked udp-evidence-*/ folder written by server-capture.sh
CLIENT_DIR = the folder written by client-test.sh
Only the Python standard library is used. All numbers are deltas of the server's own
kernel counters between snap-N-before.txt and snap-N-after.txt.
"""
import glob
import json
import os
import re
import sys


def counters(path):
    s = open(path).read()
    link = re.search(r"## ip -s -s link.*?RX:.*?\n\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)", s, re.S)
    _, rx_packets, rx_errors, rx_dropped, rx_missed = map(int, link.groups())
    udp = re.findall(r"^Udp: (.*)$", s, re.M)
    u = dict(zip(udp[0].split(), map(int, udp[1].split())))
    soft = s.split("## /proc/net/softnet_stat")[1].split("##")[0].strip().splitlines()[1:]
    softnet_drops = sum(int(line.split()[1], 16) for line in soft if line.strip())
    out = {
        "nic_rx_packets": rx_packets,
        "nic_rx_errors": rx_errors,
        "nic_rx_dropped": rx_dropped,
        "nic_rx_missed": rx_missed,
        "udp_InDatagrams": u["InDatagrams"],
        "udp_InErrors": u["InErrors"],
        "udp_RcvbufErrors": u["RcvbufErrors"],
        "softnet_drops": softnet_drops,
    }
    for k in ("rx_missed_errors", "rx_no_buffer_count"):
        m = re.search(r"^\s+%s: (\d+)" % k, s, re.M)
        if m:
            out["ethtool_" + k] = int(m.group(1))
    return out


def delta(srv, a, b):
    x, y = counters(os.path.join(srv, a)), counters(os.path.join(srv, b))
    return {k: y[k] - x[k] for k in x}


def main(srv, cli):
    idle = delta(srv, "snap-idle-start.txt", "snap-idle-end.txt")
    print("Idle baseline, 30 s, no test running:", idle)
    labels = sorted(os.path.basename(f)[:-5] for f in glob.glob(os.path.join(cli, "0[1-9]-*.json")))
    hdr = ("test", "sent", "lost", "lost%", "arrived/s", "nic_rx", "udp_in", "drops*")
    print("\n%-26s %8s %8s %6s %9s %8s %8s %6s" % hdr)
    for i, label in enumerate(labels, 1):
        c = json.load(open(os.path.join(cli, label + ".json")))
        d = delta(srv, "snap-%d-before.txt" % i, "snap-%d-after.txt" % i)
        drops = sum(v for k, v in d.items() if k not in ("nic_rx_packets", "udp_InDatagrams", "nic_rx_dropped"))
        s = c["end"].get("sum", {})
        if "lost_packets" in s:
            sent, lost = s["packets"], s["lost_packets"]
            secs = s["seconds"]
            print("%-26s %8d %8d %6.1f %9.0f %8d %8d %6d" % (
                label, sent, lost, 100.0 * lost / sent, (sent - lost) / secs,
                d["nic_rx_packets"], d["udp_InDatagrams"], drops))
        else:
            mbit = c["end"]["sum_received"]["bits_per_second"] / 1e6
            print("%-26s %8s %8s %6s %9s %8d %8d %6d   TCP %.1f Mbit/s" % (
                label, "-", "-", "-", "-", d["nic_rx_packets"], d["udp_InDatagrams"], drops, mbit))
    print("\n* drops = NIC rx_errors + rx_missed + ethtool rx_missed_errors/rx_no_buffer_count"
          " + UDP InErrors + RcvbufErrors + softnet backlog drops (all on the server)."
          "\n  nic_rx_dropped is left out: it also moves when idle (unknown protocol frames).")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
