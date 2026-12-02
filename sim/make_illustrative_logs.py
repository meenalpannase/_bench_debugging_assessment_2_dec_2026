#!/usr/bin/env python3
"""Builds the UVM-style regression logs from the harness results in ../logs/harness_*_raw.txt.

IMPORTANT: no UVM simulator was available when this package was written. Pass/fail
outcomes, counts, cycle numbers and data values come from a cycle-accurate run of the
real RTL (rtl/credit_link*.sv) under an equivalent plain-SV harness (sim/sanity_tb.sv)
in Icarus Verilog. The UVM message layout is hand-written. Times are derived as
25 ns + 10 ns * harness_cycle and may differ by about a cycle from a real UVM run.
Replace these logs with real ones by running sim/regress.sh on a UVM simulator.
"""
import re, collections

def parse(path):
    rows = []
    for line in open(path):
        m = re.match(r"(\w+) seed=(\d+) (.*)", line.strip())
        if not m: continue
        d = dict(kv.split("=") for kv in m.group(3).split() if "=" in kv)
        d = {k: (int(v) if (k != 'first_ovf_data' and re.fullmatch(r"-?\d+", v)) else v) for k, v in d.items()}
        d["status_h"] = m.group(3).split()[-1]
        rows.append((m.group(1), int(m.group(2)), d))
    return rows

ns = lambda cyc: 25 + 10 * cyc
HDR = """# =============================================================================
# NOTE: ILLUSTRATIVE LOG. Not produced by a UVM simulator.
#   Outcomes/counts/cycles/data come from running the real RTL in Icarus Verilog with
#   an equivalent plain-SV harness (sim/sanity_tb.sv). UVM message layout is hand-written.
#   Times = 25ns + 10ns*harness_cycle (approximate). Re-run sim/regress.sh for real logs.
# =============================================================================
"""

def classify(d):
    hang = d["sent"] < d["pkts"]
    ovf, sva = d["overflow"] > 0, d["credit_viol"] > 0
    firsts = [ns(c) for c in (d["first_ovf_cyc"], d["first_credit_viol_cyc"]) if c >= 0]
    first = min(firsts) if firsts else None
    if hang:            sig = "TIMEOUT(hang)+SVA"
    elif ovf and sva:   sig = "RX_OVERFLOW+SB_LOST+SVA"
    elif ovf:           sig = "RX_OVERFLOW+SB_LOST"
    elif sva:           sig = "SVA_CREDIT_RANGE"
    else:               sig = "-"
    ue = 0 if hang else 2 * d["overflow"]
    uf = 1 if hang else 0
    return hang, first, sig, ue, uf, d["credit_viol"]

buggy = parse("../logs/harness_buggy_raw.txt")
fixed = parse("../logs/harness_fixed_raw.txt")
out = [HDR, "REGRESSION SUMMARY  design: rtl/credit_link.sv   seeds: 1 2 3 4   tests: 5   runs: %d\n" % len(buggy),
       "PASS criteria: UVM_ERROR==0 and UVM_FATAL==0 and zero assertion failures\n",
       "%-26s %-4s %-6s %-12s %-26s %-8s %-9s %s" % ("TEST", "SEED", "STATUS", "FIRST_FAIL", "SIGNATURE", "UVM_ERR", "UVM_FATAL", "SVA_FAILS")]
npass = 0; sigs = collections.Counter(); ex = {}
for t, s, d in buggy:
    hang, first, sig, ue, uf, sv = classify(d)
    ok = (ue == 0 and uf == 0 and sv == 0)
    npass += ok
    out.append("%-26s %-4d %-6s %-12s %-26s %-8d %-9d %d" % (t, s, "PASS" if ok else "FAIL", ("%dns" % first) if first else "-", sig, ue, uf, sv))
    if not ok: sigs[sig] += 1; ex.setdefault(sig, (t, s))
out += ["", "TOTAL: %d runs, %d PASS, %d FAIL" % (len(buggy), npass, len(buggy) - npass), "",
        "FAILURE TRIAGE (grouped by signature, all traced to one root cause)",
        "%-26s %-6s %s" % ("SIGNATURE", "RUNS", "EXAMPLE_RUN")]
for sig, n in sigs.most_common():
    out.append("%-26s %-6d %s seed=%d" % (sig, n, *ex[sig]))
out += ["", "ROOT CAUSE: BUG-001 credit counter ignores 'send' when 'credit_ret' is high (see bugs/BUG-001_credit_inflation.md)", "",
        "COVERAGE NOTE: cover property c_send_and_return (send and credit return in the same cycle), seed 1",
        "%-26s %-14s %-14s" % ("TEST", "HITS(buggy)", "HITS(fixed)")]
fx = {(t, s): d for t, s, d in fixed}
for t, s, d in buggy:
    if s == 1: out.append("%-26s %-14d %-14d" % (t, d["coinc"], fx[(t, s)]["coinc"]))
out += ["  -> credit_smoke_test seed 1 never hits the bin, so the bug escapes there. Seeds 2-4 hit it and fail.", "",
        "RE-RUN WITH FIX: design: rtl/credit_link_fixed.sv  seeds: 1 2 3 4",
        "%-26s %s" % ("TEST", "SEEDS 1..4")]
byt = collections.defaultdict(list)
for t, s, d in fixed: byt[t].append(d["status_h"])
for t, v in byt.items(): out.append("%-26s %s" % (t, " ".join(v)))
out.append("TOTAL: %d runs, %d PASS, %d FAIL" % (len(fixed), sum(x == "PASS" for _, _, d in fixed for x in [d["status_h"]]), sum(d["status_h"] != "PASS" for _, _, d in fixed)))
open("../logs/regression_summary.log", "w").write("\n".join(out) + "\n")

# ---------------------------------------------------------------- detailed logs
def find(t, s): return next(d for tt, ss, d in buggy if tt == t and ss == s)

d = find("credit_slow_rx_test", 1); tt = ns(d["first_ovf_cyc"]); tc = ns(d["first_coinc_cyc"])
open("../logs/credit_slow_rx_test_s1.log", "w").write(HDR + f"""
UVM_INFO @ 0ns: reporter [RNTST] Running test credit_slow_rx_test...
UVM_INFO @ 0ns: reporter [UVMTOP] UVM testbench topology:
  uvm_test_top (credit_slow_rx_test)  env (credit_env)  up_agt (up_agent)  rx (link_rx_model)  sb (credit_sb)
# first send/credit_return collision at {tc}ns: DUT credit count gains one extra credit (net change should be zero). No message: nothing checks it yet
UVM_ERROR @ {tt}ns: uvm_test_top.env.rx [RX_OVERFLOW] packet seq={d['first_ovf_seq']} arrived with remote buffer full (occ={d['first_ovf_occ']} depth=4)
UVM_ERROR @ {tt}ns: uvm_test_top.env.sb [SB_LOST] packet seq={d['first_ovf_seq']} data={d['first_ovf_data']} was dropped by the receiver
UVM_INFO @ end: uvm_test_top.env.sb [SB_SUMMARY] pushed={d['pkts']} received={d['pkts']} ok={d['stored']} dropped={d['lost']} errors={d['lost']}

--- UVM Report Summary ---
** Report counts by severity
UVM_INFO :    4
UVM_WARNING : 0
UVM_ERROR :   2
UVM_FATAL :   0
** Report counts by id
[RNTST] 1
[RX_OVERFLOW] 1
[SB_LOST] 1
[SB_SUMMARY] 1
SVA failures: 0   (a_credit_range never fired: final credits={d['final_credits']}, the lost packet's missing return cancelled the inflation)
""")

d = find("credit_fast_rx_test", 1); tt = ns(d["first_credit_viol_cyc"])
open("../logs/credit_fast_rx_test_s1.log", "w").write(HDR + f"""
UVM_INFO @ 0ns: reporter [RNTST] Running test credit_fast_rx_test...
Error: a_credit_range: credits=5 exceeds remote buffer size 4
       Time: {tt} ns  Scope: tb_top.dut.u_sva.a_credit_range  File: tb/credit_sva.sv
       ... {d['credit_viol']-1} further a_credit_range failures (credits keeps drifting upward and wraps at 16)
UVM_INFO @ end: uvm_test_top.env.sb [SB_SUMMARY] pushed={d['pkts']} received={d['pkts']} ok={d['stored']} dropped=0 errors=0

--- UVM Report Summary ---
** Report counts by severity
UVM_INFO :    3
UVM_WARNING : 0
UVM_ERROR :   0      <-- UVM report is clean
UVM_FATAL :   0
SVA failures: {d['credit_viol']} (a_credit_range)   <-- only the assertion sees the bug; scoreboard and receiver model are happy
Final DUT credits = {d['final_credits']} (true value is 4)
STATUS: FAIL (assertion failures)
""")

d = find("credit_rand_test", 4); tt = ns(d["first_credit_viol_cyc"]); tc = ns(d["first_coinc_cyc"])
open("../logs/credit_rand_test_s4.log", "w").write(HDR + f"""
UVM_INFO @ 0ns: reporter [RNTST] Running test credit_rand_test...
Error: a_credit_range: credits=5 exceeds remote buffer size 4
       Time: {tt} ns  Scope: tb_top.dut.u_sva.a_credit_range  File: tb/credit_sva.sv
       ... {d['credit_viol']-1} further a_credit_range failures
# {d['coinc']} send/credit_return collisions in total. 4 + {d['coinc']} = 16 is consistent with the 4-bit counter wrapping to 0:
# the DUT now believes it has no credits, nothing is outstanding, so nobody ever returns one. Deadlock.
# packets sent before the stall: {d['sent']} of {d['pkts']}
UVM_FATAL @ 1000000ns: reporter [TIMEOUT] Watchdog timeout of '1ms' expired.

--- UVM Report Summary ---
** Report counts by severity
UVM_INFO :    1
UVM_WARNING : 0
UVM_ERROR :   0
UVM_FATAL :   1
SVA failures: {d['credit_viol']} (a_credit_range, first at {tt}ns, long before the hang)
STATUS: FAIL (hang)
""")
print("ok")
