"""VirtIO MMIO v2 behavioral testbench: magic/version, queue setup, notify+IRQ, reset, and optional Split-Virtqueue DMA."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
dev_type = int(k.get("devType", 2))
dma_en = bool(k.get("dma", False))

(out / f"Virtio{label}Tb.bsv").write_text(f'''package Virtio{label}Tb;

import ConfigReg::*;
import RegFile::*;
import RegIf::*;
import Virtio::*;

(* synthesize *)
module mkVirtio{label}Tb(Empty);
  VirtioIfc#(12, 32, {dev_type}) dut <- mkVirtio(VirtioCfg {{ dma: {str(dma_en).title()} }});
  RegFile#(Bit#(8), Bit#(32)) ram <- mkRegFileFull();
  Reg#(Bit#(12)) cyc <- mkConfigReg(0);
  Reg#(Bool) bad <- mkReg(False);
  Reg#(Bool) irqObs <- mkConfigReg(False);

  rule tick;
    cyc <= cyc + 1;
    if (cyc > 800) begin $display("TIMEOUT"); $finish(1); end
  endrule

  rule obs_irq;
    irqObs <= dut.irq;
  endrule

  rule dma_ram;
    let req = dut.dma.req;
    Bit#(8) idx = truncate(req.addr >> 2);
    Bit#(32) old = ram.sub(idx);
    Bool doInit = (cyc >= 1 && cyc <= 4);
    Bit#(8) ia = idx;
    Bit#(32) iv = req.wdata;
    case (cyc)
      1: begin ia = 8'h11; iv = 32'h0000_0000; end // avail.idx=0 -> desc0
      2: begin ia = 8'h00; iv = 32'h0000_0100; end // desc0.addr = 0x100
      3: begin ia = 8'h03; iv = 32'h0000_0002; end // desc0.flags = WRITE
      4: begin ia = 8'h40; iv = 32'h0; end
    endcase
    if (doInit || (dut.dma.valid && req.write)) ram.upd(ia, iv);
    dut.dma.ready(!doInit && dut.dma.valid);
    dut.dma.resp(!doInit && dut.dma.valid, RegRsp {{ rdata: old, err: False }});
  endrule

  rule run (cyc >= 8 && cyc[1:0] == 0);
    Bool failNow = False;
    case (cyc >> 2)
      2: begin
        let r0 <- dut.regs.access(RegReq {{ addr: 12'h000, write: False, wdata: 0, wstrb: 4'hF }});
        if (r0.rdata != 32'h7472_6976) begin $display("FAIL magic=%08h", r0.rdata); failNow = True; end
      end
      3: begin
        let _ <- dut.regs.access(RegReq {{ addr: 12'h070, write: True, wdata: 32'h0F, wstrb: 4'hF }});
      end
      4: begin
        let r1 <- dut.regs.access(RegReq {{ addr: 12'h004, write: False, wdata: 0, wstrb: 4'hF }});
        if (r1.rdata != 2) begin $display("FAIL ver=%08h", r1.rdata); failNow = True; end
      end
      5: begin
        let _ <- dut.regs.access(RegReq {{ addr: 12'h038, write: True, wdata: 32'd16, wstrb: 4'hF }});
      end
      6: begin
        if ({str(dma_en).title()}) begin
          let _ <- dut.regs.access(RegReq {{ addr: 12'h080, write: True, wdata: 32'h0000_0000, wstrb: 4'hF }});
        end
      end
      7: begin
        if ({str(dma_en).title()}) begin
          let _ <- dut.regs.access(RegReq {{ addr: 12'h090, write: True, wdata: 32'h0000_0040, wstrb: 4'hF }}); // avail @ 0x40
        end
      end
      8: begin
        if ({str(dma_en).title()}) begin
          let _ <- dut.regs.access(RegReq {{ addr: 12'h0A0, write: True, wdata: 32'h0000_0200, wstrb: 4'hF }}); // used @ 0x200
        end
      end
      9: begin
        let _ <- dut.regs.access(RegReq {{ addr: 12'h044, write: True, wdata: 1, wstrb: 4'hF }});
      end
      10: begin
        let _ <- dut.regs.access(RegReq {{ addr: 12'h050, write: True, wdata: 0, wstrb: 4'hF }});
      end
      20: begin
        if (!irqObs || dut.notifyCount != 1) begin
          $display("FAIL notify irq=%b cnt=%0d", irqObs, dut.notifyCount);
          failNow = True;
        end
        if ({str(dma_en).title()} && (ram.sub(8'h81) != 1 || ram.sub(8'h40) == 0)) begin
          $display("FAIL split-vq dma used=%0d buf=%08h", ram.sub(8'h81), ram.sub(8'h40));
          failNow = True;
        end
      end
      21: begin
        let _ <- dut.regs.access(RegReq {{ addr: 12'h064, write: True, wdata: 1, wstrb: 4'hF }});
      end
      23: begin
        if (irqObs) begin $display("FAIL ack irq still high"); failNow = True; end
        let _ <- dut.regs.access(RegReq {{ addr: 12'h070, write: True, wdata: 0, wstrb: 4'hF }});
      end
      25: begin
        let rq <- dut.regs.access(RegReq {{ addr: 12'h044, write: False, wdata: 0, wstrb: 4'hF }});
        if (rq.rdata[0] != 0) begin $display("FAIL reset did not clear queue_ready"); failNow = True; end
        if (bad || failNow) $finish(1);
        $display("PASS virtio");
        $finish(0);
      end
    endcase
    if (failNow) bad <= True;
  endrule
endmodule
endpackage
''', encoding="utf-8")
