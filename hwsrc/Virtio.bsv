package Virtio;

import ConfigReg::*;
import RegIf::*;
import VirtioRegs::*;

typedef struct {
  Bool dma;
} VirtioCfg;

interface VirtioIfc#(numeric type aw, numeric type dw, numeric type devType);
  interface RegIf#(aw, dw)      regs;
  interface RegManager#(32, 32) dma;
  (* always_ready *) method Bool irq;
  (* always_ready *) method Bit#(32) notifyCount;
endinterface

typedef enum { VIdle, VRdAvail, VRdDescAddr, VRdDescFlags, VDataXfer, VWrUsedId, VWrUsedIdx } VDmaSt deriving (Bits, Eq);

module mkVirtio#(VirtioCfg cfg)(VirtioIfc#(aw, dw, devType))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 12, aw), Add#(_w0, 1, dw), Add#(_w1, 32, dw));

  VirtioRegsIfc#(aw, dw) r <- mkVirtioRegs;

  Integer myDev = valueOf(devType);

  Reg#(Bit#(32)) istaR    <- mkConfigReg(0);
  Reg#(Bit#(32)) ncntR    <- mkConfigReg(0);
  Reg#(Bit#(32)) cfgGenR  <- mkConfigReg(0);
  Reg#(Bit#(32)) rngR     <- mkConfigReg(32'h5A5A_7711);
  Reg#(Bit#(32)) blk0R    <- mkConfigReg(32'h5642_4C4B); // "VBLK"

  Reg#(Bool)     clrQryP[2]  <- mkCReg(2, False);
  Reg#(Bool)     doClrQryR   <- mkConfigReg(False);
  Reg#(Bool)     istaSetP[2] <- mkCReg(2, False);
  Reg#(Bool)     istaClrP[2] <- mkCReg(2, False);
  Reg#(Bit#(32)) istaClrV[2] <- mkCReg(2, 0);

  Wire#(Bool)            dmaRdy  <- mkDWire(False);
  Wire#(Bool)            dmaRspV <- mkDWire(False);
  Wire#(RegRsp#(32))     dmaRspX <- mkDWire(unpack(0));
  Reg#(VDmaSt)           dmaSt   <- mkConfigReg(VIdle);
  Reg#(Bool)             dmaBusy <- mkConfigReg(False);
  Reg#(Bool)             dmaSent <- mkConfigReg(False);
  Reg#(RegReq#(32, 32))  dmaReq  <- mkConfigReg(unpack(0));
  Reg#(Bool)             kickP[2] <- mkCReg(2, False);
  Reg#(Bit#(16))         dIdx    <- mkConfigReg(0);
  Reg#(Bit#(32))         dAddr   <- mkConfigReg(0);
  Reg#(Bit#(16))         dFlags  <- mkConfigReg(0);
  Reg#(Bit#(16))         usedIdx <- mkConfigReg(0);

  Bit#(32) feat0 = 32'h0000_0001;
  Bit#(32) feat1 = 32'h0000_0001;

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_id;
    r.arch_id_in(32'h0600_0043);
    r.cap_in(fromInteger(myDev));
    r.version_in(32'h0001_0000);
    r.magic_in(32'h7472_6976);
    r.vio_version_in(32'h0000_0002);
    r.device_id_in(fromInteger(myDev));
    r.vendor_id_in(32'h5852_4F58);
    r.device_features_in((r.device_features_sel_sel == 0) ? feat0 : ((r.device_features_sel_sel == 1) ? feat1 : 0));
    r.queue_num_max_in((r.queue_sel_idx < 2) ? 32'd64 : 32'd0);
    r.interrupt_status_in(istaR);
    r.config_gen_in(cfgGenR);
  endrule

  rule clr_qready (doClrQryR);
    doClrQryR <= False;
    r.queue_ready_en_in(0);
  endrule

  rule step_virtio (!doClrQryR);
    rngR <= { rngR[30:0], rngR[31] ^ rngR[21] ^ rngR[1] ^ rngR[0] };
    if (clrQryP[0]) begin
      clrQryP[0] <= False;
      doClrQryR  <= True;
      istaR      <= 0;
      if (cfg.dma && !dmaBusy) begin
        dmaSt   <= VIdle;
        usedIdx <= 0;
      end
    end else begin
      Bit#(32) nxIsta = istaR;
      if (istaClrP[0]) begin
        istaClrP[0] <= False;
        nxIsta = nxIsta & ~istaClrV[0];
      end
      if (istaSetP[0]) begin
        istaSetP[0] <= False;
        nxIsta = nxIsta | 32'h1;
      end

      if (cfg.dma) begin
        if (!dmaBusy) begin
          case (dmaSt)
            VIdle: if (kickP[0]) begin
              kickP[0] <= False;
              if (r.queue_desc_lo != 0 || r.queue_driver_lo != 0 || r.queue_device_lo != 0) begin
                dmaReq  <= RegReq { addr: r.queue_driver_lo + 4, write: False, wdata: 0, wstrb: 4'hF };
                dmaBusy <= True;
                dmaSent <= False;
                dmaSt   <= VRdAvail;
              end
            end
            VRdDescAddr: begin
              dmaReq  <= RegReq { addr: r.queue_desc_lo + (zeroExtend(dIdx) << 4), write: False, wdata: 0, wstrb: 4'hF };
              dmaBusy <= True;
              dmaSent <= False;
            end
            VRdDescFlags: begin
              dmaReq  <= RegReq { addr: r.queue_desc_lo + (zeroExtend(dIdx) << 4) + 12, write: False, wdata: 0, wstrb: 4'hF };
              dmaBusy <= True;
              dmaSent <= False;
            end
            VDataXfer: begin
              Bool devWr = (myDev == 4) || (dFlags[1] == 1'b1);
              Bit#(32) wv = (myDev == 4) ? rngR : blk0R;
              dmaReq  <= RegReq { addr: dAddr, write: devWr, wdata: wv, wstrb: 4'hF };
              dmaBusy <= True;
              dmaSent <= False;
            end
            VWrUsedId: begin
              dmaReq  <= RegReq { addr: r.queue_device_lo + 8, write: True, wdata: zeroExtend(dIdx), wstrb: 4'hF };
              dmaBusy <= True;
              dmaSent <= False;
            end
            VWrUsedIdx: begin
              dmaReq  <= RegReq { addr: r.queue_device_lo + 4, write: True, wdata: zeroExtend(usedIdx + 1), wstrb: 4'hF };
              dmaBusy <= True;
              dmaSent <= False;
            end
            default: noAction;
          endcase
        end else if (dmaRspV) begin
          dmaBusy <= False;
          dmaSent <= False;
          case (dmaSt)
            VRdAvail:     begin dIdx <= dmaRspX.rdata[15:0]; dmaSt <= VRdDescAddr; end
            VRdDescAddr:  begin dAddr <= dmaRspX.rdata; dmaSt <= VRdDescFlags; end
            VRdDescFlags: begin dFlags <= dmaRspX.rdata[15:0]; dmaSt <= VDataXfer; end
            VDataXfer:    begin
              if (myDev == 2 && dFlags[1] == 1'b0) blk0R <= dmaRspX.rdata;
              dmaSt <= VWrUsedId;
            end
            VWrUsedId:    dmaSt <= VWrUsedIdx;
            VWrUsedIdx: begin
              usedIdx <= usedIdx + 1;
              nxIsta  = nxIsta | 32'h1;
              dmaSt   <= VIdle;
            end
            default: dmaSt <= VIdle;
          endcase
        end else if (!dmaSent && dmaRdy) begin
          dmaSent <= True;
        end
      end

      istaR <= nxIsta;
    end
  endrule

  interface RegIf regs;
    method ActionValue#(RegRsp#(dw)) access(RegReq#(aw, dw) req);
      Bit#(12) a = truncate(req.addr);
      if (req.write) begin
        Bit#(32) v = truncate(req.wdata);
        if (a == 12'h050 && r.queue_ready_en == 1'b1 && r.status[2] == 1'b1) begin
          ncntR <= ncntR + 1;
          if (cfg.dma && (r.queue_desc_lo != 0 || r.queue_driver_lo != 0)) begin
            kickP[1] <= True;
          end else begin
            istaSetP[1] <= True;
          end
        end else if (a == 12'h064) begin
          istaClrP[1] <= True;
          istaClrV[1] <= v;
        end else if (a == 12'h070 && v == 0) begin
          clrQryP[1] <= True;
          cfgGenR    <= cfgGenR + 1;
        end
      end
      let rsp <- r.regs.access(req);
      return rsp;
    endmethod
  endinterface

  interface RegManager dma;
    method Bool valid = cfg.dma && dmaBusy && !dmaSent;
    method RegReq#(32, 32) req = dmaReq;
    method Action ready(Bool v); dmaRdy._write(v); endmethod
    method Action resp(Bool v, RegRsp#(32) x);
      dmaRspV._write(v);
      dmaRspX._write(x);
    endmethod
  endinterface

  method Bool irq = (istaR != 0);
  method Bit#(32) notifyCount = ncntR;
endmodule

endpackage
