#include "server-queue.h"

#include <cassert>
#include <chrono>
#include <future>
#include <iostream>
#include <stdexcept>

int main() {
    using namespace std::chrono_literals;
    {
        // A stop issued while the model is loading must survive start_loop().
        server_queue queue;
        queue.terminate();
        auto loop = std::async(std::launch::async, [&] { queue.start_loop(); });
        const bool returned = loop.wait_for(1s) == std::future_status::ready;
        if (!returned) queue.terminate();
        loop.get();
        assert(returned);
    }
    {
        server_queue queue;
        std::promise<void> entered;
        bool signaled = false;
        queue.on_update_slots([&] {
            if (!signaled) {
                signaled = true;
                entered.set_value();
            }
        });
        auto loop = std::async(std::launch::async, [&] { queue.start_loop(); });
        assert(entered.get_future().wait_for(1s) == std::future_status::ready);
        queue.terminate();
        assert(loop.wait_for(1s) == std::future_status::ready);
        loop.get();
    }
    {
        // Exception cleanup must join the yielding worker before queue destruction.
        server_queue queue;
        queue.on_update_slots([] { throw std::runtime_error("callback failed"); });
        bool caught = false;
        try { queue.start_loop(); }
        catch (const std::runtime_error &) { caught = true; }
        assert(caught);
    }
    std::cout << "JNI queue: early stop, active stop and exception cleanup passed\n";
}
