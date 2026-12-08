"""VirtIO MMIO v2 behavioral testbench: magic/version, feature negotiation, queue setup, notify+IRQ, reset."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
dev_type = int(cfg.get("knobs", {}).get("devType", 2))

(out / "VirtioTb.bsv").write_text(f'''package VirtioTb;

import RegIf::*;
import Virtio::*;

(* synthesize *)
module mkVirtioTb(Empty);
  VirtioIfc#(12, 32, {dev_type}) dut <- mkVirtio(VirtioCfg {{ reserved: 0 }});
  Reg#(Bit#(8)) cyc <- mkReg(0);
  Reg#(Bool) bad <- mkReg(False);

  rule tick;
    cyc <= cyc + 1;
  endrule

  rule run (cyc >= 2 && cyc[0] == 0);
    case (cyc >> 1)
      1: begin
        let r0 <- dut.regs.access(RegReq {{ addr: 12'h000, write: False, wdata: 0, wstrb: 4'hF }});
        if (r0.rdata != 32'h7472_6976) begin $display("FAIL magic=%08h", r0.rdata); bad <= True; end
        let _ <- dut.regs.access(RegReq {{ addr: 12'h070, write: True, wdata: 32'h0F, wstrb: 4'hF }});
      end
      2: begin
        let r1 <- dut.regs.access(RegReq {{ addr: 12'h004, write: False, wdata: 0, wstrb: 4'hF }});
        if (r1.rdata != 2) begin $display("FAIL ver=%08h", r1.rdata); bad <= True; end
        let _ <- dut.regs.access(RegReq {{ addr: 12'h038, write: True, wdata: 32'd16, wstrb: 4'hF }});
      end
      3: begin
        let _ <- dut.regs.access(RegReq {{ addr: 12'h044, write: True, wdata: 1, wstrb: 4'hF }});
      end
      4: begin
        let _ <- dut.regs.access(RegReq {{ addr: 12'h050, write: True, wdata: 0, wstrb: 4'hF }});
      end
      5: begin
        if (!dut.irq || dut.notifyCount != 1) begin
          $display("FAIL notify irq=%b cnt=%0d", dut.irq, dut.notifyCount);
          bad <= True;
        end
        let _ <- dut.regs.access(RegReq {{ addr: 12'h064, write: True, wdata: 1, wstrb: 4'hF }});
      end
      6: begin
        if (dut.irq) begin $display("FAIL ack irq still high"); bad <= True; end
        let _ <- dut.regs.access(RegReq {{ addr: 12'h070, write: True, wdata: 0, wstrb: 4'hF }});
      end
      8: begin
        let rq <- dut.regs.access(RegReq {{ addr: 12'h044, write: False, wdata: 0, wstrb: 4'hF }});
        if (rq.rdata[0] != 0) begin $display("FAIL reset did not clear queue_ready"); bad <= True; end
      end
      default: if ((cyc >> 1) >= 9) begin
        if (bad) $finish(1);
        else begin $display("PASS VirtioTb"); $finish(0); end
      end
    endcase
  endrule
endmodule

endpackage
''', encoding="utf-8")
