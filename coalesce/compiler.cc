#include "cadet.h"

// A synthetic compiler workload. Keep real work in the loop across
// optimizer settings, including a voluntary yield and remote preemption.
class Build {
    volatile word sum;
public:
    explicit Build(word seed) : sum(seed) {}
    void add(word first, word last) {
        for (word i = first; i <= last; ++i) sum = sum + i;
    }
    word result() const { return sum; }
};

extern "C" void compiler(word message, word ticket) {
    for (;;) {
        Build job(message);
        job.add(1, 4096);
        yield_slice();
        job.add(4097, 1UL << 24);
        pair next = reply_receive(job.result(), ticket);
        message = next.value;
        ticket = next.tag;
    }
}
