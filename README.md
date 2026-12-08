# virtio

VirtIO-MMIO v2 transport (`virtio,mmio`) supporting Net/Blk/Console/RNG device IDs, feature negotiation, split-virtqueue setup, notify, and IRQ ACK.

## Registers

| Offset | Name | Description |
| :---: | :---: | :---: |
| 0x000 | `magic` | `0x74726976` (`virt`) |
| 0x004 | `version` | `2` (VirtIO 1.0+ MMIO) |
| 0x008 | `device_id` | `devType` (`1`=Net, `2`=Blk, `3`=Console, `4`=RNG) |
| 0x010..0x024 | `features` | Device/Driver feature negotiation & selectors |
| 0x030..0x050 | `queue_*` | Queue selector, `QueueNumMax`, `QueueNum`, `QueueReady`, `QueueNotify` |
| 0x060..0x070 | `irq` / `status` | `InterruptStatus`, `InterruptACK`, `Status` handshake |
| 0x080..0x0AC | `queue_addr` | 64-bit Desc/Driver/Device ring addresses |

