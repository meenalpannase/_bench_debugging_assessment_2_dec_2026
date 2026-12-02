#!/bin/sh
# Plain-SV (Icarus) sanity regression: runs the 5 scenario configs x seeds on one RTL file.
# usage: ./run_harness_regress.sh ../rtl/credit_link.sv "1 2 3"
RTL=${1:-../rtl/credit_link.sv}; SEEDS=${2:-"1 2 3"}
run() { # name npkt gap dmin dmax seed
  iverilog -g2012 -P sanity_tb.NPKT=$2 -P sanity_tb.GAP_MAX=$3 -P sanity_tb.DRAIN_MIN=$4 -P sanity_tb.DRAIN_MAX=$5 \
           -o /tmp/h_$1.vvp sanity_tb.sv $RTL || exit 1
  printf "%s seed=%s " "$1" "$6"; vvp /tmp/h_$1.vvp +seed=$6 | grep pkts
}
for s in $SEEDS; do
  run credit_smoke_test      20   8 0 2  $s
  run credit_rand_test       200  3 0 3  $s
  run credit_slow_rx_test    300  0 6 10 $s
  run credit_fast_rx_test    1000 0 0 0  $s
  run credit_burst_idle_test 400  6 2 5  $s
done
