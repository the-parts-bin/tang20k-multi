# Game Gear

The [Master System core](../sms/) built as a Game Gear: only [rtl/config.sv](rtl/config.sv) is here, everything
else, how to use it and how it is built and tested included, is in [cores/sms](../sms/README.md).

    make -C ../sms bitstreams cores     # both consoles; this one becomes build/gg.t20

Games (`.gg`) go to `images/gg/` on the card.

GPL-3.0 ([LICENSE](LICENSE)).
