# USB host, full and low speed

nand2mario's [usb_hid_host](https://github.com/nand2mario/usb_hid_host) v2,
commit 37fa8f2 (Apache 2.0, [LICENSE](LICENSE)), and Olof Kindgren's SERV in it
(ISC, [serv/LICENSE](serv/LICENSE)): copied unchanged, with the firmware as it
comes (`usb_hid_host_fw.hex`). Ours are `usb_ports.sv`, two of them, one for each
port, behind the reports that the low-speed host ([rtl/usb](../usb)) gives, and
`defs.v`, which has to come first in a project.

It needs 48 MHz, about 1000 LUTs and 5 block RAMs a port. The menu and the NES
have it. The PCs are too full and keep the low-speed host.

Keyboards, gamepads that describe themselves as USB asks (HID), wired Xbox 360
pads and what passes for them, and hubs with them. Two pads on one hub are one to
`usb_ports`. A Switch Pro controller (or a pad set to be one) has its
directions, A, B and Y right, but not X, nor select and start.
