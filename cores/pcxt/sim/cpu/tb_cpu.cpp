// SingleStepTests (sim/cpu/singlestep.py's SST2 files) on rtl/cpu/cpu186.sv:
// each test's registers are loaded through the core's test port, its memory
// into the model below, one instruction runs (until inst_done), and the
// registers (flags under the test's mask) and the memory it wrote are
// compared.
//
//   Vcpu186 TESTS.sst... [-v] [-n COUNT] [-q]
//   Vcpu186 -bin PROGRAM
//
// -bin runs a program (tools/cputest) instead: loaded at 1000:0000 with
// every segment register 1000h and SP FFFEh, until HLT; what it writes to
// port E9h is printed.
//
// Memory and I/O answer in the clock after the request (I/O reads give FFh,
// as the tests expect). -v prints every access of the failing tests' runs.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "Vcpu186.h"
#include "verilated.h"

namespace {

enum Reg { AX, BX, CX, DX, CS, SS, DS, ES, SP, BP, SI, DI, IP, FLAGS, NREGS };
const char *reg_names[NREGS] = {"ax", "bx", "cx", "dx", "cs", "ss", "ds", "es",
				"sp", "bp", "si", "di", "ip", "flags"};

struct Test {
	std::string name;
	unsigned length;
	uint16_t init[NREGS], fin[NREGS], flags_mask;
	std::vector<std::pair<uint32_t, uint8_t>> init_ram, fin_ram;
};

bool load_tests(const char *path, std::vector<Test> &tests)
{
	FILE *f = fopen(path, "rb");
	if (!f) {
		perror(path);
		return false;
	}
	char magic[4];
	if (fread(magic, 1, 4, f) != 4 || memcmp(magic, "SST2", 4)) {
		fprintf(stderr, "%s: not a test file\n", path);
		return false;
	}
	auto u16 = [&] { uint16_t v = 0; return fread(&v, 2, 1, f) == 1 ? v : uint16_t(0); };
	auto u32 = [&] { uint32_t v = 0; return fread(&v, 4, 1, f) == 1 ? v : 0u; };
	auto u8 = [&] { uint8_t v = 0; return fread(&v, 1, 1, f) == 1 ? v : uint8_t(0); };
	while (true) {
		Test t;
		uint16_t n;
		if (fread(&n, 2, 1, f) != 1)
			break;
		t.name.resize(n);
		if (fread(t.name.data(), 1, n, f) != n)
			break;
		t.length = u16();
		for (auto &r : t.init) r = u16();
		for (uint32_t i = 0, c = u32(); i < c; i++) {
			uint32_t a = u32();
			t.init_ram.push_back({a, u8()});
		}
		for (auto &r : t.fin) r = u16();
		t.flags_mask = u16();
		for (uint32_t i = 0, c = u32(); i < c; i++) {
			uint32_t a = u32();
			t.fin_ram.push_back({a, u8()});
		}
		tests.push_back(std::move(t));
	}
	fclose(f);
	return true;
}

// The state vector's 16-bit fields, AX highest
void put_state(VlWide<7> &v, const uint16_t *regs)
{
	for (int i = 0; i < 7; i++)
		v[i] = 0;
	for (int r = 0; r < NREGS; r++) {
		int bit = (NREGS - 1 - r) * 16;
		v[bit / 32] |= uint32_t(regs[r]) << (bit % 32);
	}
}

uint16_t get_reg(const VlWide<7> &v, int r)
{
	int bit = (NREGS - 1 - r) * 16;
	return v[bit / 32] >> (bit % 32);
}

class Harness {
public:
	Harness() : mem_(1 << 20) {}
	bool verbose = false;
	long clocks = 0;      // the last test's, load to inst_done

	std::string run(const Test &t)
	{
		std::fill(mem_.begin(), mem_.end(), 0);
		for (auto [a, v] : t.init_ram)
			mem_[a] = v;
		cpu_.rst = 0;
		cpu_.intr = 0;
		cpu_.stall = 0;
		cpu_.m_ack = 0;
		put_state(cpu_.ld_state, t.init);
		cpu_.ld_en = 1;
		tick();
		tick();
		cpu_.ld_en = 0;
		bool acked = false;
		for (int i = 0; i < 200000; i++) {
			tick();
			if (cpu_.inst_done) {
				clocks = i + 1;
				return compare(t);
			}
			// The bus: an answer in the next clock
			if (acked) {
				cpu_.m_ack = 0;
				acked = false;
			} else if (cpu_.m_req) {
				uint32_t a = cpu_.m_addr & 0xfffff;
				uint8_t d = 0xff;
				if (cpu_.m_inta)
					d = 0x08;
				else if (cpu_.m_io) {
					if (verbose)
						printf("  %s port %04x %02x\n", cpu_.m_we ? "out" : "in ", a & 0xffff,
						       cpu_.m_we ? cpu_.m_wdata : 0xff);
				} else if (cpu_.m_we) {
					mem_[a] = cpu_.m_wdata;
					if (verbose)
						printf("  write %05x = %02x\n", a, cpu_.m_wdata);
				} else {
					d = mem_[a];
					if (verbose)
						printf("  read  %05x = %02x\n", a, d);
				}
				cpu_.m_rdata = d;
				cpu_.m_ack = 1;
				acked = true;
			}
		}
		return " timeout";
	}

	int run_bin(const char *path)
	{
		FILE *f = fopen(path, "rb");
		if (!f) {
			perror(path);
			return 2;
		}
		std::fill(mem_.begin(), mem_.end(), 0);
		size_t n = fread(&mem_[0x10000], 1, 0x10000, f);
		fclose(f);
		uint16_t regs[NREGS] = {0, 0, 0, 0, 0x1000, 0x1000, 0x1000, 0x1000, 0xfffe, 0, 0, 0, 0, 0xf002};
		put_state(cpu_.ld_state, regs);
		cpu_.rst = 0;
		cpu_.intr = 0;
		cpu_.stall = 0;
		cpu_.m_ack = 0;
		cpu_.ld_en = 1;
		tick();
		tick();
		cpu_.ld_en = 0;
		bool acked = false;
		uint64_t insts = 0;
		for (uint64_t i = 0; i < 100000000; i++) {
			tick();
			if (cpu_.inst_done)
				insts++;
			if (cpu_.halted) {
				printf("(%zu bytes, %llu instructions, %llu clocks)\n", n, (unsigned long long)insts,
				       (unsigned long long)i);
				return 0;
			}
			if (acked) {
				cpu_.m_ack = 0;
				acked = false;
			} else if (cpu_.m_req) {
				uint32_t a = cpu_.m_addr & 0xfffff;
				uint8_t d = 0xff;
				if (cpu_.m_io) {
					if (cpu_.m_we && (a & 0xffff) == 0xe9) {
						putchar(cpu_.m_wdata);
						fflush(stdout);
					}
				} else if (cpu_.m_we)
					mem_[a] = cpu_.m_wdata;
				else
					d = mem_[a];
				cpu_.m_rdata = d;
				cpu_.m_ack = 1;
				acked = true;
			}
		}
		printf("timeout\n");
		return 1;
	}

private:
	void tick()
	{
		cpu_.clk = 1;
		cpu_.eval();
		cpu_.clk = 0;
		cpu_.eval();
	}

	std::string compare(const Test &t)
	{
		std::string diff;
		char buf[96];
		for (int r = 0; r < NREGS; r++) {
			uint16_t got = get_reg(cpu_.dbg_state, r);
			uint16_t mask = r == FLAGS ? t.flags_mask : 0xffff;
			if ((got ^ t.fin[r]) & mask) {
				snprintf(buf, sizeof buf, " %s=%04x (want %04x)", reg_names[r], got, t.fin[r]);
				diff += buf;
			}
		}
		// A divide error pushes the flags, whose undefined ones are the
		// 8088's leftovers: compared under the test's mask like FLAGS
		uint32_t fa = 0xfffff + 1;
		bool divide = !t.name.compare(0, 3, "div") || !t.name.compare(0, 4, "idiv") ||
			      !t.name.compare(0, 3, "aam");
		if (divide && uint16_t(t.init[SP] - 6) == t.fin[SP])
			fa = ((uint32_t(t.fin[SS]) << 4) + uint16_t(t.fin[SP] + 4)) & 0xfffff;
		for (auto [a, v] : t.fin_ram) {
			uint8_t m = a == fa ? t.flags_mask : a == ((fa + 1) & 0xfffff) ? t.flags_mask >> 8 : 0xff;
			if ((mem_[a] ^ v) & m) {
				snprintf(buf, sizeof buf, " [%05x]=%02x (want %02x)", a, mem_[a], v);
				diff += buf;
			}
		}
		return diff;
	}

	Vcpu186 cpu_;
	std::vector<uint8_t> mem_;
};

}  // namespace

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	std::vector<const char *> files;
	bool verbose = false, quiet = false;
	size_t limit = SIZE_MAX;
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "-v"))
			verbose = true;
		else if (!strcmp(argv[i], "-q"))
			quiet = true;
		else if (!strcmp(argv[i], "-n") && i + 1 < argc)
			limit = atoi(argv[++i]);
		else if (!strcmp(argv[i], "-bin") && i + 1 < argc) {
			Harness h;
			return h.run_bin(argv[++i]);
		}
		else if (argv[i][0] != '+')
			files.push_back(argv[i]);
	}
	if (files.empty()) {
		fprintf(stderr, "usage: %s TESTS.sst... [-v] [-q] [-n COUNT]\n", argv[0]);
		return 2;
	}
	Harness h;
	size_t total = 0, total_failed = 0;
	for (const char *file : files) {
		std::vector<Test> tests;
		if (!load_tests(file, tests))
			return 2;
		size_t run = 0, failed = 0;
		long clk = 0;
		for (size_t i = 0; i < tests.size() && run < limit; i++, run++) {
			std::string diff = h.run(tests[i]);
			clk += h.clocks;
			if (!diff.empty()) {
				if (failed < 3 && !quiet) {
					printf("FAIL %s #%zu %s:%s\n", file, i, tests[i].name.c_str(), diff.c_str());
					if (verbose) {
						h.verbose = true;
						h.run(tests[i]);
						h.verbose = false;
					}
				}
				failed++;
			}
		}
		const char *base = strrchr(file, '/');
		printf("%-12s %zu/%zu  %.1f clocks\n", base ? base + 1 : file, run - failed, run,
		       run ? double(clk) / run : 0.0);
		total += run;
		total_failed += failed;
	}
	printf("total: %zu/%zu passed\n", total - total_failed, total);
	return total_failed ? 1 : 0;
}
