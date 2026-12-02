#!/bin/sh
# Regression driver. usage: sh regress.sh [rtl_file] ["seeds"]
# PASS criteria (all three must hold):
#   UVM_ERROR == 0, UVM_FATAL == 0, and no assertion failure lines in the log.
RTL=${1:-../rtl/credit_link.sv}
SEEDS=${2:-"1 2 3 4"}
make comp RTL=$RTL || exit 1
printf "%-26s %-5s %-6s %-9s %-9s %s\n" TEST SEED STATUS UVM_ERR UVM_FATAL SVA_FAILS
for t in $(grep -v '^#' regress.list); do
  for s in $SEEDS; do
    make run TEST=$t SEED=$s RTL=$RTL > /dev/null 2>&1
    log=../logs/${t}_s${s}.log
    ue=$(grep 'UVM_ERROR :' $log | awk '{print $NF}');  ue=${ue:-NA}
    uf=$(grep 'UVM_FATAL :' $log | awk '{print $NF}');  uf=${uf:-NA}
    sv=$(grep -c 'a_credit_range\|a_seq_incr' $log)
    st=FAIL; [ "$ue" = 0 ] && [ "$uf" = 0 ] && [ "$sv" = 0 ] && st=PASS
    printf "%-26s %-5s %-6s %-9s %-9s %s\n" $t $s $st $ue $uf $sv
  done
done
