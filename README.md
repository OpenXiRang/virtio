# virtio

VirtIO MMIO v2 transport controller IP (`RegIf` APB4 slave + optional `RegManager` Split-Virtqueue DMA).

## Features

- VirtIO MMIO v2 (`magic=0x74726976`, `version=2`, configurable `devType` 1=net, 2=blk, 3=console, 4=rng).
- Optional `RegManager#(32,32)` Split-Virtqueue DMA (`dma: true`): on `QUEUE_NOTIFY`, reads `avail` ring, fetches descriptor from `queue_desc_lo`, executes RNG LFSR / BLK disk / Console transfer, writes `used` ring, and raises `interrupt_status[0]` IRQ.
