`timescale 1ns/1ps
package credit_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  `uvm_analysis_imp_decl(_up)
  `uvm_analysis_imp_decl(_rx)

  //--------------------------------------------------------------------------
  // Configuration of the remote receiver model
  //--------------------------------------------------------------------------
  class link_cfg extends uvm_object;
    `uvm_object_utils(link_cfg)
    int unsigned buf_depth = 4;   // remote buffer entries == initial credits
    int unsigned drain_min = 0;   // cycles between two buffer pops
    int unsigned drain_max = 0;
    function new(string name = "link_cfg"); super.new(name); endfunction
  endclass

  //--------------------------------------------------------------------------
  // Transactions
  //--------------------------------------------------------------------------
  class up_item extends uvm_sequence_item;
    rand bit [31:0]   data;
    rand int unsigned gap;                 // idle cycles before this push
    constraint c_gap { gap <= 16; }
    `uvm_object_utils_begin(up_item)
      `uvm_field_int(data, UVM_ALL_ON)
      `uvm_field_int(gap,  UVM_ALL_ON | UVM_NOCOMPARE)
    `uvm_object_utils_end
    function new(string name = "up_item"); super.new(name); endfunction
  endclass

  class rx_item extends uvm_object;
    bit [7:0]  seq;
    bit [31:0] data;
    bit        dropped;                    // remote buffer was full: packet lost
    time       t;
    `uvm_object_utils_begin(rx_item)
      `uvm_field_int(seq,     UVM_ALL_ON)
      `uvm_field_int(data,    UVM_ALL_ON)
      `uvm_field_int(dropped, UVM_ALL_ON)
    `uvm_object_utils_end
    function new(string name = "rx_item"); super.new(name); endfunction
  endclass

  //--------------------------------------------------------------------------
  // Upstream agent (active): driver, sequencer, monitor
  //--------------------------------------------------------------------------
  typedef uvm_sequencer #(up_item) up_sequencer;

  class up_driver extends uvm_driver #(up_item);
    `uvm_component_utils(up_driver)
    virtual up_if vif;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual up_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", {"vif not set for ", get_full_name()})
    endfunction

    task run_phase(uvm_phase phase);
      vif.drv_cb.s_valid <= 1'b0;
      vif.drv_cb.s_data  <= '0;
      wait (vif.rst_n === 1'b1);
      @(vif.drv_cb);                              // align to the clock
      forever begin
        seq_item_port.get_next_item(req);
        repeat (req.gap) @(vif.drv_cb);
        vif.drv_cb.s_valid <= 1'b1;
        vif.drv_cb.s_data  <= req.data;
        do @(vif.drv_cb); while (!vif.drv_cb.s_ready);   // accepted on the edge where ready was high
        vif.drv_cb.s_valid <= 1'b0;
        seq_item_port.item_done();
      end
    endtask
  endclass

  class up_monitor extends uvm_monitor;
    `uvm_component_utils(up_monitor)
    virtual up_if vif;
    uvm_analysis_port #(up_item) ap;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      ap = new("ap", this);
      if (!uvm_config_db#(virtual up_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", {"vif not set for ", get_full_name()})
    endfunction

    task run_phase(uvm_phase phase);
      forever begin
        @(vif.mon_cb);
        if (vif.rst_n && vif.mon_cb.s_valid && vif.mon_cb.s_ready) begin
          up_item t = up_item::type_id::create("t");     // new object per transaction
          t.data = vif.mon_cb.s_data;
          ap.write(t);
        end
      end
    endtask
  endclass

  class up_agent extends uvm_agent;
    `uvm_component_utils(up_agent)
    up_sequencer sqr;
    up_driver    drv;
    up_monitor   mon;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      mon = up_monitor::type_id::create("mon", this);
      if (get_is_active() == UVM_ACTIVE) begin
        sqr = up_sequencer::type_id::create("sqr", this);
        drv = up_driver::type_id::create("drv", this);
      end
    endfunction

    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      if (get_is_active() == UVM_ACTIVE)
        drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  //--------------------------------------------------------------------------
  // Remote receiver model: finite buffer, returns credits after a drain delay.
  // Flags an overflow if the DUT sends without real buffer space.
  //--------------------------------------------------------------------------
  class link_rx_model extends uvm_component;
    `uvm_component_utils(link_rx_model)

    virtual link_if                vif;
    link_cfg                       cfg;
    uvm_analysis_port #(rx_item)   ap;

    int unsigned occ, wait_cnt, n_overflow;
    bit          ret_d;                    // credit_ret value the DUT sees at this edge
    bit          cv_send, cv_ret;
    int unsigned cv_occ;

    covergroup cg_credit;
      option.per_instance = 1;
      cp_occ  : coverpoint cv_occ  { bins o[] = {[0:4]}; }
      cp_send : coverpoint cv_send;
      cp_ret  : coverpoint cv_ret;
      x_credit: cross cp_occ, cp_send, cp_ret;   // send && ret is the corner that hid BUG-001
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_credit = new();
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      ap = new("ap", this);
      if (!uvm_config_db#(virtual link_if)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", {"vif not set for ", get_full_name()})
      if (!uvm_config_db#(link_cfg)::get(this, "", "cfg", cfg))
        `uvm_fatal("NOCFG", {"cfg not set for ", get_full_name()})
    endfunction

    task run_phase(uvm_phase phase);
      vif.drv_cb.credit_ret <= 1'b0;
      wait (vif.rst_n === 1'b1);
      forever begin
        @(vif.drv_cb);
        cv_ret  = ret_d;
        cv_send = vif.drv_cb.tx_valid;
        cv_occ  = occ;
        ret_d   = 1'b0;

        // buffer pops (and returns a credit) after a programmable delay
        if (occ > 0 && wait_cnt == 0) begin
          occ--;
          ret_d    = 1'b1;
          wait_cnt = (cfg.drain_max > cfg.drain_min) ?
                     $urandom_range(cfg.drain_max, cfg.drain_min) : cfg.drain_min;
        end
        else if (wait_cnt > 0) wait_cnt--;
        vif.drv_cb.credit_ret <= ret_d;

        // packet arrival
        if (vif.drv_cb.tx_valid) begin
          rx_item r = rx_item::type_id::create("r");
          r.seq  = vif.drv_cb.tx_seq;
          r.data = vif.drv_cb.tx_data;
          r.t    = $time;
          if (occ >= cfg.buf_depth) begin
            r.dropped = 1'b1;
            n_overflow++;
            `uvm_error("RX_OVERFLOW",
              $sformatf("packet seq=%0d arrived with remote buffer full (occ=%0d depth=%0d)",
                        r.seq, occ, cfg.buf_depth))
          end
          else occ++;
          ap.write(r);
        end
        cg_credit.sample();
      end
    endtask
  endclass

  //--------------------------------------------------------------------------
  // Scoreboard: in-order data and sequence-number check, flags lost packets
  //--------------------------------------------------------------------------
  class credit_sb extends uvm_scoreboard;
    `uvm_component_utils(credit_sb)

    uvm_analysis_imp_up #(up_item, credit_sb) up_imp;
    uvm_analysis_imp_rx #(rx_item, credit_sb) rx_imp;

    up_item      exp_q[$];
    bit [7:0]    exp_seq;
    int unsigned n_up, n_rx, n_ok, n_drop, n_err;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      up_imp = new("up_imp", this);
      rx_imp = new("rx_imp", this);
    endfunction

    function void write_up(up_item t);
      n_up++;
      exp_q.push_back(t);
    endfunction

    function void write_rx(rx_item r);
      up_item e;
      n_rx++;
      if (exp_q.size() == 0) begin
        n_err++;
        `uvm_error("SB_EXTRA", $sformatf("packet seq=%0d data=%08h with nothing expected", r.seq, r.data))
        return;
      end
      e = exp_q.pop_front();

      if (r.seq !== exp_seq) begin
        n_err++;
        `uvm_error("SB_SEQ", $sformatf("sequence number exp=%0d act=%0d", exp_seq, r.seq))
      end
      exp_seq = exp_seq + 8'd1;                       // DUT counts every packet it sends

      if (r.dropped) begin
        n_drop++; n_err++;
        `uvm_error("SB_LOST", $sformatf("packet seq=%0d data=%08h was dropped by the receiver", r.seq, e.data))
      end
      else if (r.data !== e.data) begin
        n_err++;
        `uvm_error("SB_DATA", $sformatf("seq=%0d data exp=%08h act=%08h", r.seq, e.data, r.data))
      end
      else n_ok++;
    endfunction

    function void check_phase(uvm_phase phase);
      if (exp_q.size() != 0)
        `uvm_error("SB_LEFTOVER", $sformatf("%0d expected packets never reached the receiver", exp_q.size()))
      if (n_ok == 0)
        `uvm_fatal("SB_NOCMP", "no packet compared: check connections and stimulus")
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("SB_SUMMARY",
        $sformatf("pushed=%0d received=%0d ok=%0d dropped=%0d errors=%0d",
                  n_up, n_rx, n_ok, n_drop, n_err), UVM_NONE)
    endfunction
  endclass

  //--------------------------------------------------------------------------
  // Environment
  //--------------------------------------------------------------------------
  class credit_env extends uvm_env;
    `uvm_component_utils(credit_env)
    up_agent      up_agt;
    link_rx_model rx;
    credit_sb     sb;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      up_agt = up_agent::type_id::create("up_agt", this);
      rx     = link_rx_model::type_id::create("rx", this);
      sb     = credit_sb::type_id::create("sb", this);
    endfunction

    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      up_agt.mon.ap.connect(sb.up_imp);
      rx.ap.connect(sb.rx_imp);
    endfunction
  endclass

  //--------------------------------------------------------------------------
  // Sequence
  //--------------------------------------------------------------------------
  class up_rand_seq extends uvm_sequence #(up_item);
    `uvm_object_utils(up_rand_seq)
    int unsigned n_pkts  = 50;
    int unsigned gap_max = 3;

    function new(string name = "up_rand_seq"); super.new(name); endfunction

    task body();
      repeat (n_pkts) begin
        req = up_item::type_id::create("req");
        start_item(req);
        if (!req.randomize() with { gap <= local::gap_max; })
          `uvm_fatal("RANDFAIL", "up_item randomize failed")
        finish_item(req);
      end
    endtask
  endclass

  //--------------------------------------------------------------------------
  // Tests
  //--------------------------------------------------------------------------
  class credit_base_test extends uvm_test;
    `uvm_component_utils(credit_base_test)
    credit_env   env;
    link_cfg     cfg;
    int unsigned n_pkts  = 50;
    int unsigned gap_max = 3;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    virtual function void configure(); endfunction       // derived tests set the knobs

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      cfg = link_cfg::type_id::create("cfg");
      configure();
      uvm_config_db#(link_cfg)::set(this, "env.rx", "cfg", cfg);
      env = credit_env::type_id::create("env", this);
      uvm_top.set_timeout(1ms, 0);                        // hang detector
    endfunction

    task run_phase(uvm_phase phase);
      up_rand_seq seq = up_rand_seq::type_id::create("seq");
      phase.raise_objection(this);
      seq.n_pkts  = n_pkts;
      seq.gap_max = gap_max;
      seq.start(env.up_agt.sqr);
      fork
        begin wait (env.sb.n_rx >= n_pkts); end
        begin #200us; `uvm_error("DRAIN_TMO", "receiver did not see all packets in time") end
      join_any
      disable fork;
      phase.drop_objection(this);
    endtask
  endclass

  // Light traffic. Passes on most seeds even with the bug present (coverage hole).
  class credit_smoke_test extends credit_base_test;
    `uvm_component_utils(credit_smoke_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void configure();
      n_pkts = 20;  gap_max = 8;
      cfg.drain_min = 0;  cfg.drain_max = 2;
    endfunction
  endclass

  class credit_rand_test extends credit_base_test;
    `uvm_component_utils(credit_rand_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void configure();
      n_pkts = 200;  gap_max = 3;
      cfg.drain_min = 0;  cfg.drain_max = 3;
    endfunction
  endclass

  // Saturated sender, slow receiver: fills the remote buffer.
  class credit_slow_rx_test extends credit_base_test;
    `uvm_component_utils(credit_slow_rx_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void configure();
      n_pkts = 300;  gap_max = 0;
      cfg.drain_min = 6;  cfg.drain_max = 10;
    endfunction
  endclass

  // Saturated sender, fast receiver: buffer never fills, so only the SVA sees the bug.
  class credit_fast_rx_test extends credit_base_test;
    `uvm_component_utils(credit_fast_rx_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void configure();
      n_pkts = 1000;  gap_max = 0;
      cfg.drain_min = 0;  cfg.drain_max = 0;
    endfunction
  endclass

  class credit_burst_idle_test extends credit_base_test;
    `uvm_component_utils(credit_burst_idle_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void configure();
      n_pkts = 400;  gap_max = 6;
      cfg.drain_min = 2;  cfg.drain_max = 5;
    endfunction
  endclass

endpackage
