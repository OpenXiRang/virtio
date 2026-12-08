package Virtio;

import RegIf::*;
import VirtioRegs::*;

typedef struct {
  Bit#(1) reserved;
} VirtioCfg;

interface VirtioIfc#(numeric type aw, numeric type dw, numeric type devType);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
  (* always_ready *) method Bit#(32) notifyCount;
endinterface

module mkVirtio#(VirtioCfg cfg)(VirtioIfc#(aw, dw, devType))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 12, aw), Add#(_w0, 1, dw), Add#(_w1, 32, dw));

  VirtioRegsIfc#(aw, dw) r <- mkVirtioRegs;

  Reg#(Bit#(32)) istaR   <- mkReg(0);
  Reg#(Bit#(32)) ncntR   <- mkReg(0);
  Reg#(Bit#(32)) cfgGenR <- mkReg(0);
  Reg#(Bool)     clrQryR <- mkReg(False);

  Bit#(32) feat0 = 32'h0000_0001;
  Bit#(32) feat1 = 32'h0000_0001;

  rule drive_id;
    r.arch_id_in(32'h0600_0043);
    r.cap_in(fromInteger(valueOf(devType)));
    r.version_in(32'h0001_0000);
    r.magic_in(32'h7472_6976);
    r.vio_version_in(32'h0000_0002);
    r.device_id_in(fromInteger(valueOf(devType)));
    r.vendor_id_in(32'h5852_4F58);
    r.device_features_in((r.device_features_sel_sel == 0) ? feat0 : ((r.device_features_sel_sel == 1) ? feat1 : 0));
    r.queue_num_max_in((r.queue_sel_idx < 2) ? 32'd64 : 32'd0);
    r.interrupt_status_in(istaR);
    r.config_gen_in(cfgGenR);
    if (clrQryR) begin
      r.queue_ready_en_in(0);
      clrQryR <= False;
    end
  endrule

  interface RegIf regs;
    method ActionValue#(RegRsp#(dw)) access(RegReq#(aw, dw) req);
      Bit#(12) a = truncate(req.addr);
      if (req.write) begin
        Bit#(32) v = truncate(req.wdata);
        if (a == 12'h050 && r.queue_ready_en == 1'b1 && r.status[2] == 1'b1) begin
          istaR <= istaR | 32'h1;
          ncntR <= ncntR + 1;
        end else if (a == 12'h064) begin
          istaR <= istaR & ~v;
        end else if (a == 12'h070 && v == 0) begin
          istaR <= 0;
          clrQryR <= True;
          cfgGenR <= cfgGenR + 1;
        end
      end
      let rsp <- r.regs.access(req);
      return rsp;
    endmethod
  endinterface

  method Bool irq = (istaR != 0);
  method Bit#(32) notifyCount = ncntR;
endmodule

endpackage
