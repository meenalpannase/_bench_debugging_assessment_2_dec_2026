# credit_link: UVM testbench + RTL with an injected bug

A credit-based flow-control link adapter, a UVM environment for it, an injected design bug, a regression log and a bug report.

## Scenario
`credit_link` accepts packets on a valid/ready port and sends them to a remote receiver that has a small buffer (4 entries). There is no ready on the output: the DUT may send only while it holds a credit, and the receiver returns one credit each time it frees a slot. Each packet carries a sequence number.

## Layout
| Path | Content |
|---|---|
| `rtl/credit_link.sv` | DUT **with BUG-001** |
| `rtl/credit_link_fixed.sv` | Reference DUT with the fix |
| `tb/credit_if.sv` | `up_if` and `link_if` with clocking blocks |
| `tb/credit_pkg.sv` | Items, driver, monitor, agent, remote receiver model (+ covergroup), scoreboard, env, sequence, 5 tests |
| `tb/credit_sva.sv` | Bound assertions: `a_credit_range`, `a_seq_incr`, cover `c_send_and_return` |
| `tb/tb_top.sv` | Clock, reset, DUT, config_db, `run_test()` |
| `sim/Makefile`, `sim/regress.sh`, `sim/regress.list` | VCS / Questa / Xcelium flow and regression driver |
| `sim/sanity_tb.sv`, `sim/run_harness_regress.sh` | Plain-SV harness that runs in Icarus Verilog |
| `logs/regression_summary.log` | 20-run regression on the buggy RTL, triage, then 20/20 on the fixed RTL |
| `logs/credit_*_s*.log` | Detailed logs: data loss, assertion-only failure, hang |
| `bugs/BUG-001_credit_inflation.md` | Bug report |

## What was actually run, and what was not
- **The RTL was simulated** (Icarus Verilog 12) with `sim/sanity_tb.sv`, a plain-SV harness with the same traffic, receiver model, checks and assertion-style credit check. The bug and fix behave as described, 20/20 pass on the fixed RTL.
- **The UVM testbench was not compiled or run.** No UVM-capable simulator was available. Expect to fix small compile issues on first use.
- **The logs are illustrative.** Pass/fail, counts, cycles and data come from the harness runs (see the note at the top of every log). The UVM message layout is hand-written and times are approximate. Replace them by running `sh regress.sh` on a UVM simulator.

## Run
```
cd sim
sh regress.sh                              # buggy RTL, seeds 1-4
sh regress.sh ../rtl/credit_link_fixed.sv  # fixed RTL
make comp && make run TEST=credit_slow_rx_test SEED=1
sh run_harness_regress.sh ../rtl/credit_link.sv "1 2 3 4"   # Icarus-only check
python3 make_illustrative_logs.py          # regenerates the illustrative logs
```

## Exercise ideas
1. Find the bug from `logs/` and the RTL, without opening `bugs/`.
2. Explain why `credit_fast_rx_test` passes the scoreboard but fails the assertion.
3. Write a directed sequence that hits `c_send_and_return` at every receiver occupancy.
4. Add a shadow credit counter to the receiver model and compare it with `dut.credits`.
5. Add mid-test reset support to the driver, receiver model and scoreboard.
