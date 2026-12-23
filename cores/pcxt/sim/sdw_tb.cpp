// Simulation of the SD card writer (tools/sdwrite) with the SD card and
// serial port models: its serial port is a pseudo-terminal, for
// tools/sdwrite/sdwrite.py --no-load --port PATH.
//
//   Vsdw_sim --pty-link PATH [--sd card.img | --sd-mb N] [--sd-save out.img]
//            [--sdsc] [--fill BYTE] [--sd-log]
//
// --sd       the card's contents; --sd-mb a card of N MB filled with --fill
//            (default 0)
// Runs until SIGINT or SIGTERM, then writes the card to --sd-save and
// prints what the models counted.
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fcntl.h>
#include <string>
#include <termios.h>
#include <unistd.h>
#include <vector>

#include "Vsdw_sim.h"
#include "verilated.h"

static const double CLK_HZ = 27e6;
static uint64_t now;

#include "models.h"

static volatile sig_atomic_t stop;
static void on_signal(int) { stop = 1; }

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	std::string sd_file, save, link;
	size_t mb = 0;
	int fill = 0;
	SdCard sd;
	Serial ser;
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		auto next = [&]() { return i + 1 < argc ? std::string(argv[++i]) : std::string(); };
		if (a == "--sd") sd_file = next();
		else if (a == "--sd-mb") mb = atoi(next().c_str());
		else if (a == "--sd-save") save = next();
		else if (a == "--pty-link") link = next();
		else if (a == "--fill") fill = strtol(next().c_str(), nullptr, 0);
		else if (a == "--sdsc") sd.sdhc = false;
		else if (a == "--sd-log") sd.log = true;
	}
	if (!sd_file.empty()) {
		FILE *f = fopen(sd_file.c_str(), "rb");
		if (!f) { perror(sd_file.c_str()); return 1; }
		fseek(f, 0, SEEK_END);
		sd.image.resize(ftell(f));
		fseek(f, 0, SEEK_SET);
		if (fread(sd.image.data(), 1, sd.image.size(), f) != sd.image.size()) return 1;
		fclose(f);
	} else
		sd.image.assign((mb ? mb : 64) << 20, (uint8_t)fill);
	if (!ser.open_pty(link))
		return 1;
	signal(SIGINT, on_signal);
	signal(SIGTERM, on_signal);
	fflush(stdout);

	Vsdw_sim *d = new Vsdw_sim;
	d->rst = 1;
	d->uart_rx = 1;
	d->sdc_miso = 1;
	int ok_d = 0, failed_d = 0;
	while (!stop) {
		if (now == 64)
			d->rst = 0;
		d->clk = 0;
		d->eval();
		d->clk = 1;
		d->eval();
		sd.step(d);
		ser.step(d);
		if (d->card_ok != ok_d || d->failed != failed_d) {
			printf("[%9.3f ms] card_ok %d failed %d\n", now / CLK_HZ * 1e3, d->card_ok, d->failed);
			fflush(stdout);
			ok_d = d->card_ok;
			failed_d = d->failed;
		}
		now++;
	}
	if (!save.empty()) {
		FILE *f = fopen(save.c_str(), "wb");
		if (!f || fwrite(sd.image.data(), 1, sd.image.size(), f) != sd.image.size()) {
			perror(save.c_str());
			return 1;
		}
		fclose(f);
	}
	printf("%.1f ms; sd: %llu commands, %llu blocks read, %llu written, %llu errors; serial: %llu bytes to the writer, %llu from it\n",
	       now / CLK_HZ * 1e3, (unsigned long long)sd.commands, (unsigned long long)sd.rd_blocks,
	       (unsigned long long)sd.wr_blocks, (unsigned long long)sd.errors,
	       (unsigned long long)ser.to_pc, (unsigned long long)ser.from_pc);
	delete d;
	return sd.errors ? 1 : 0;
}
