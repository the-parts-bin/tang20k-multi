# USB host

One host for the board's two USB ports, low and full speed: keyboards, mice and
gamepads, which can be ordinary (HID) or wired Xbox 360 ones and what passes for them.

| | |
|---|---|
| `usb8_host.sv` | both ports' pins in, reports out: what a core uses |
| `usb8_cpu.sv` | a small 8-bit processor: the part of Padauk's 15-bit instruction set that SDCC's `pdk15` target emits, two clocks an instruction |
| `usb8_sie.sv` | the line engine: packets between the processor's RAM and one of the ports |
| `fw/usb8.c` | the firmware |
| `usb8.hex` | the firmware, built |

About 460 LUTs, 250 registers and 3 block RAMs (two for the firmware's 2048 words,
one for the RAM), at exactly 48 MHz.

## What it gives

For each port a type (nothing, keyboard, mouse, gamepad), and reports: a
keyboard's and a mouse's as they send them in the boot protocol, a pad's made
to look the same whatever it is: X and Y in bytes 0 and 1 (00, 7F, FF, from the
stick or the D-pad), buttons 1-4 in byte 5's bits 4-7, select and start in byte
6's bits 4 and 5, the shoulder buttons L and R in its bits 0 and 1. An Xbox pad's
buttons come as X, A, B, Y.

## What it doesn't do

Hubs. Several devices behind one plug: only the first interface it knows is used,
so a wireless receiver for a keyboard and a mouse is one of them. Rumble. Pads that
need a protocol of their own, such as the Switch Pro. Pads whose directions are
more than 255 bits into the report.

## The firmware

Every millisecond both ports get their start of frame (low speed: a
keep-alive), then each port at most one step of what it is doing. So nothing a
device does holds up the other port; only setting up is one port at a time.

    fw/mkfw.py                # SDCC 4.5; --sdcc and --share if it isn't installed

The script puts in its own `__gptrget` (the processor's return stack isn't in its
RAM, which SDCC's counts on) and refuses a program with instructions that the
processor doesn't have. Tables can't be `const` arrays for the same reason: see
`req()`. `|=` with a single bit becomes such an instruction in places: `+=` helps.

## Tests

`make -C ../tests` runs the processor against a model of its instructions, and
all of it with two simulated devices at a time, which answer at any moment, with
clocks that are off by as much as USB allows, and check what they are sent.

An 8BitDo Ultimate 2C Wired and a keyboard work on the board.
