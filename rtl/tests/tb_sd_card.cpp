// rtl/storage/sd_card.sv with the launch parameters, against the SD card
// model of cores/pcxt/sim: every block of an image reaches the right place on
// the card, and nothing outside it is touched.
#include "Vsd_card.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <vector>
#include <fcntl.h>
#include <termios.h>
#include <unistd.h>
static uint64_t now = 0;                        // (what models.h expects)
static constexpr double CLK_HZ = 25.2e6;
#include "models.h"

static Vsd_card *d;
static SdCard card;
static int bad = 0;
struct Pins { uint8_t sdc_clk, sdc_cs_n, sdc_mosi, sdc_miso; };     // the model's names
#define CHECK(c) do { if (!(c)) { printf("line %d: %s\n", __LINE__, #c); bad++; } } while (0)

static void tick()
{
	d->clk = 0; d->eval();
	d->clk = 1; d->eval();
	Pins p{d->sd_clk, d->sd_cs_n, d->sd_mosi, d->sd_miso};
	card.step(&p);
	d->sd_miso = p.sdc_miso;
	now++;
}
static void reset()
{
	d->rst = 1; d->save_base = 0; d->m_req = 0; d->m_we = 0;
	for (int i = 0; i < 20; i++) tick();
	d->rst = 0;
	for (int i = 0; i < 9000000 && !d->card_ok; i++) tick();
	CHECK(d->card_ok);
}
// Returns m_err
static bool request(uint32_t lba, int n, bool write)
{
	for (int i = 0; i < 9000000 && !(d->card_ok && d->m_idle); i++) tick();
	d->m_lba = lba; d->m_count = n; d->m_write = write; d->m_req = 1;
	for (int i = 0; i < 9000000 && !d->m_done; i++) tick();
	CHECK(d->m_done);
	bool e = d->m_err;
	d->m_req = 0; tick(); tick();
	return e;
}
static uint8_t rd(int a) { d->m_addr = a; tick(); tick(); return d->m_rdata; }
static uint8_t pat(uint32_t blk, int i) { return blk * 7 + (blk >> 8) + i * 3; }

int main()
{
	const uint32_t blocks = 16384, base = IMG_SIZE ? IMG_BASE : 0, size = IMG_SIZE ? IMG_SIZE : blocks;
	card.image.resize(blocks * 512);
	for (uint32_t b = 0; b < blocks; b++)
		for (int i = 0; i < 512; i++) card.image[b * 512 + i] = pat(b, i);
	for (int sdhc = 1; sdhc >= 0; sdhc--) {
		card.sdhc = sdhc;
		d = new Vsd_card;
		reset();
		CHECK(d->sectors == size);
		auto before = card.image;
		// reads: the first, the last, in between, several at once
		for (auto [l, n] : {std::pair<uint32_t, int>{0, 1}, {size - 1, 1}, {size - 8, 8}, {777, 5}}) {
			CHECK(!request(l, n, false));
			for (int k = 0; k < n; k++)
				for (int i = 0; i < 512; i += 37) CHECK(rd(k * 512 + i) == pat(base + l + k, i));
		}
		CHECK(card.image == before);
		// writes: only their own blocks change
		for (uint32_t l : {0u, 100u, size - 2}) {
			for (int i = 0; i < 1024; i++) { d->m_addr = i; d->m_wdata = i ^ l ^ 0x5a; d->m_we = 1; tick(); }
			d->m_we = 0;
			CHECK(!request(l, 2, true));
			for (int i = 0; i < 1024; i++) before[(base + l) * 512 + i] = i ^ l ^ 0x5a;
			CHECK(card.image == before);
		}
		// past the end: an error, no block touched, and it recovers
		if (IMG_SIZE) {
			for (uint32_t l : {size, size + 1, 0x0fffffffu, 0x10000000u, 0xffffffffu - base}) {
				uint64_t r = card.rd_blocks, w = card.wr_blocks;
				CHECK(request(l, 1, true));
				CHECK(request(l, 1, false));
				CHECK(card.rd_blocks == r && card.wr_blocks == w);
			}
			CHECK(request(size - 1, 2, true));      // one in, one out
			for (int i = 0; i < 512; i++) before[(base + size - 1) * 512 + i] = card.image[(base + size - 1) * 512 + i];
			CHECK(card.image == before);
			CHECK(!request(3, 1, false));
			CHECK(rd(5) == pat(base + 3, 5) );
			CHECK(d->sectors == size);              // (after the card's new start)
		}
		// the file for saves: bit 31 leads there, if there is one, and only with an image
		CHECK(!IMG_SIZE || request(0x80000000u, 1, true));
		const uint32_t sb = 9000;
		d->save_base = sb;
		if (IMG_SIZE) {
			before = card.image;
			CHECK(!request(0x80000003u, 1, false));
			for (int i = 0; i < 512; i++) CHECK(rd(i) == pat(sb + 3, i));
			for (int i = 0; i < 512; i++) { d->m_addr = i; d->m_wdata = i * 5 ^ 0x33; d->m_we = 1; tick(); }
			d->m_we = 0;
			CHECK(!request(0x8000000fu, 1, true));
			for (int i = 0; i < 512; i++) before[(sb + 15) * 512 + i] = i * 5 ^ 0x33;
			CHECK(request(0x80000010u, 1, true));
			CHECK(request(0xffffffffu, 1, true));
			CHECK(!request(3, 1, false));
			CHECK(rd(5) == pat(base + 3, 5));
			CHECK(card.image == before);
		} else {
			before = card.image;
			CHECK(!sdhc || request(0x80000003u, 1, true));  // (past the card's end)
			CHECK(card.image == before);
		}
		card.image.assign(blocks * 512, 0);
		for (uint32_t b = 0; b < blocks; b++)
			for (int i = 0; i < 512; i++) card.image[b * 512 + i] = pat(b, i);
		delete d;
	}
	printf("sd_card, %s: %s\n", IMG_SIZE ? "image" : "whole card", bad ? "FAILED" : "pass");
	return bad != 0;
}
