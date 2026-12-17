// =================================================================================================
// Author information
//   Author name: Joseph Greene
// Project information
//   Project title: Harmonic Series Computer
//   Purpose: Compute the harmonic sum H(N) using a multithreaded C++ driver backed by
//            SIMD x86-64 assembly (AVX or AVX-512).
//   Project files: src/cppdriver.cpp, src/avx/computehsum.asm, src/avx512/computehsum.asm,
//                  src/asm_time.asm, src/general-macros.inc
// =================================================================================================

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <future>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#ifndef HSUM_ISA
#define HSUM_ISA "unknown"
#endif

const uint64_t MULTITHREAD_THRESHOLD = 1000000;

enum class OutputFormat {
    Human,
    Json,
    Csv,
};

struct RunMetrics {
    std::string isa;
    uint64_t term_count;
    uint64_t active_threads;
    unsigned int hardware_concurrency;
    uint64_t start_tsc;
    uint64_t end_tsc;
    uint64_t elapsed_tsc;
    uint64_t nanoseconds;
    double seconds;
    double gterms_per_sec;
    double harmonic_sum;
    uint64_t harmonic_sum_hex;
    double final_term;
};

// Assembly functions
extern "C" uint64_t gettime();
extern "C" double computehsum(uint64_t start, uint64_t end, double* final_term);

static double threaded_compute(uint64_t term_count, uint64_t thread_count, double* final_term);
static bool parse_u64(const char* text, uint64_t* out);
static std::string format_u64(uint64_t value);
static std::string format_hex_u64(uint64_t value);
static void print_usage(const char* prog);
static void print_human(const RunMetrics& m);
static void print_json(const RunMetrics& m);
static void print_csv(const RunMetrics& m);

int main(int argc, char* argv[]) {
    using std::cin;
    using std::cout;

    uint64_t term_count = 0;
    bool have_term_count = false;
    bool have_thread_count = false;
    unsigned int hw_threads = std::thread::hardware_concurrency();
    uint64_t thread_count = (hw_threads > 0) ? static_cast<uint64_t>(hw_threads) : 1;
    OutputFormat format = OutputFormat::Human;

    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        if (arg == "--json") {
            format = OutputFormat::Json;
        } else if (arg == "--csv") {
            format = OutputFormat::Csv;
        } else if (arg == "-h" || arg == "--help") {
            print_usage(argv[0]);
            return 0;
        } else if (!arg.empty() && arg[0] == '-') {
            std::cerr << "Error: unknown option '" << arg << "'\n";
            print_usage(argv[0]);
            return 1;
        } else if (!have_term_count) {
            if (!parse_u64(argv[i], &term_count)) {
                std::cerr << "Error: invalid term_count '" << arg << "'\n";
                print_usage(argv[0]);
                return 1;
            }
            have_term_count = true;
        } else if (!have_thread_count) {
            if (!parse_u64(argv[i], &thread_count) || thread_count == 0) {
                std::cerr << "Error: thread_count must be a positive integer.\n";
                return 1;
            }
            have_thread_count = true;
        } else {
            std::cerr << "Error: unexpected positional argument '" << arg << "'\n";
            print_usage(argv[0]);
            return 1;
        }
    }

    if (!have_term_count) {
        cout << "\n# of terms to compute in the harmonic sum: ";
        if (!(cin >> term_count)) {
            std::cerr << "Error: invalid term count.\n";
            return 1;
        }
    }

    uint64_t active_threads = 1;
    if (term_count >= MULTITHREAD_THRESHOLD && thread_count > 1) {
        active_threads = std::min<uint64_t>(thread_count, term_count);
    }

    if (format == OutputFormat::Human) {
        cout << "Computing H(" << format_u64(term_count) << ") using " << active_threads
             << " thread(s) (detected hardware concurrency: " << hw_threads << ")." << std::endl;
    }

    const auto wall_start = std::chrono::steady_clock::now();
    const uint64_t start_tsc = gettime();

    double harmonic_sum = 0.0;
    double final_term = 0.0;

    if (term_count > 0) {
        if (active_threads == 1) {
            harmonic_sum = computehsum(1, term_count, &final_term);
        } else {
            harmonic_sum = threaded_compute(term_count, active_threads, &final_term);
        }
    }

    const uint64_t end_tsc = gettime();
    const auto wall_end = std::chrono::steady_clock::now();

    const uint64_t elapsed_tsc = end_tsc - start_tsc;
    const uint64_t nanoseconds = static_cast<uint64_t>(
        std::chrono::duration_cast<std::chrono::nanoseconds>(wall_end - wall_start).count());
    const double seconds = static_cast<double>(nanoseconds) / 1e9;
    const double gterms_per_sec = (nanoseconds > 0)
        ? (static_cast<double>(term_count) / static_cast<double>(nanoseconds))
        : 0.0;

    // Copy the IEEE-754 double bit pattern safely without violating strict aliasing.
    uint64_t harmonic_sum_hex = 0;
    std::memcpy(&harmonic_sum_hex, &harmonic_sum, sizeof(harmonic_sum_hex));

    const RunMetrics metrics{
        HSUM_ISA,
        term_count,
        active_threads,
        hw_threads,
        start_tsc,
        end_tsc,
        elapsed_tsc,
        nanoseconds,
        seconds,
        gterms_per_sec,
        harmonic_sum,
        harmonic_sum_hex,
        final_term,
    };

    switch (format) {
        case OutputFormat::Human:
            print_human(metrics);
            break;
        case OutputFormat::Json:
            print_json(metrics);
            break;
        case OutputFormat::Csv:
            print_csv(metrics);
            break;
    }

    return 0;
}

static void print_usage(const char* prog) {
    std::cerr << "Usage: " << prog << " [term_count [thread_count]] [--json | --csv] [--help]\n";
}

static void print_human(const RunMetrics& m) {
    using std::cout;
    cout << "Stats:"
         << "\n- ISA:                 " << m.isa
         << "\n- Start TSC:           " << format_u64(m.start_tsc)
         << "\n- End TSC:             " << format_u64(m.end_tsc)
         << "\n- Elapsed TSC ticks:   " << format_u64(m.elapsed_tsc) << " (invariant reference)"
         << "\n- Elapsed nanoseconds: " << format_u64(m.nanoseconds) << " ns"
         << "\n- Elapsed seconds:     " << std::fixed << std::setprecision(6) << m.seconds << " s"
         << "\n- Throughput:          " << std::fixed << std::setprecision(3) << m.gterms_per_sec << " Gterms/s"
         << "\n- H(" << format_u64(m.term_count) << ") = " << std::setprecision(15) << m.harmonic_sum;

    cout << std::fixed << std::setprecision(18);

    cout << "\n\nResults:"
         << "\n- Sum: " << m.harmonic_sum
         << "\n- Sum in hex: " << format_hex_u64(m.harmonic_sum_hex)
         << "\n- Final term: " << m.final_term
         << std::endl;
}

static void print_json(const RunMetrics& m) {
    std::cout << "{\n"
              << "  \"isa\": \"" << m.isa << "\",\n"
              << "  \"terms\": " << m.term_count << ",\n"
              << "  \"threads\": " << m.active_threads << ",\n"
              << "  \"hardware_concurrency\": " << m.hardware_concurrency << ",\n"
              << "  \"start_tsc\": " << m.start_tsc << ",\n"
              << "  \"end_tsc\": " << m.end_tsc << ",\n"
              << "  \"elapsed_tsc\": " << m.elapsed_tsc << ",\n"
              << "  \"elapsed_ns\": " << m.nanoseconds << ",\n"
              << std::fixed
              << "  \"elapsed_s\": " << std::setprecision(9) << m.seconds << ",\n"
              << "  \"gterms_per_sec\": " << std::setprecision(6) << m.gterms_per_sec << ",\n"
              << "  \"sum\": " << std::setprecision(18) << m.harmonic_sum << ",\n"
              << "  \"sum_hex\": \"" << format_hex_u64(m.harmonic_sum_hex) << "\",\n"
              << "  \"final_term\": " << std::setprecision(18) << m.final_term << "\n"
              << "}\n";
}

static void print_csv(const RunMetrics& m) {
    std::cout << "isa,terms,threads,hardware_concurrency,start_tsc,end_tsc,elapsed_tsc,"
                 "elapsed_ns,elapsed_s,gterms_per_sec,sum,sum_hex,final_term\n"
              << m.isa << ','
              << m.term_count << ','
              << m.active_threads << ','
              << m.hardware_concurrency << ','
              << m.start_tsc << ','
              << m.end_tsc << ','
              << m.elapsed_tsc << ','
              << m.nanoseconds << ','
              << std::fixed
              << std::setprecision(9) << m.seconds << ','
              << std::setprecision(6) << m.gterms_per_sec << ','
              << std::setprecision(18) << m.harmonic_sum << ','
              << format_hex_u64(m.harmonic_sum_hex) << ','
              << std::setprecision(18) << m.final_term << '\n';
}

static double threaded_compute(uint64_t term_count, uint64_t thread_count, double* final_term) {
    std::vector<std::future<double>> futures;
    std::vector<double> final_terms(thread_count, 0.0);
    futures.reserve(thread_count);

    const uint64_t base_length = term_count / thread_count;
    const uint64_t remainder = term_count % thread_count;
    uint64_t cursor = 1;

    for (uint64_t i = 0; i < thread_count; ++i) {
        const uint64_t chunk_len = base_length + (i < remainder ? 1 : 0);
        const uint64_t thread_start = cursor;
        const uint64_t thread_end = cursor + chunk_len - 1;
        cursor = thread_end + 1;

        futures.push_back(std::async(
            std::launch::async, computehsum, thread_start, thread_end, &final_terms[i]));
    }

    double total_sum = 0.0;
    for (uint64_t i = 0; i < thread_count; ++i) {
        total_sum += futures[i].get();
    }

    *final_term = final_terms[thread_count - 1];
    return total_sum;
}

static bool parse_u64(const char* text, uint64_t* out) {
    if (text == nullptr || text[0] == '\0' || text[0] == '-') {
        return false;
    }
    char* endptr = nullptr;
    unsigned long long val = std::strtoull(text, &endptr, 10);
    if (endptr == text || *endptr != '\0') {
        return false;
    }
    *out = static_cast<uint64_t>(val);
    return true;
}

// Format a 64-bit unsigned integer with comma thousands separators.
static std::string format_u64(uint64_t value) {
    std::string raw = std::to_string(value);
    std::string formatted;
    formatted.reserve(raw.size() + raw.size() / 3);
    for (size_t i = 0; i < raw.size(); ++i) {
        if (i > 0 && (raw.size() - i) % 3 == 0) {
            formatted.push_back(',');
        }
        formatted.push_back(raw[i]);
    }
    return formatted;
}

// Format a 64-bit value as a 0x-prefixed 16-digit uppercase hex string.
static std::string format_hex_u64(uint64_t value) {
    std::ostringstream oss;
    oss << "0x" << std::hex << std::uppercase << std::setw(16) << std::setfill('0') << value;
    return oss.str();
}
