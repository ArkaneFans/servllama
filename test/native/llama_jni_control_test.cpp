#include "servllama-jni-control.h"

#include <cassert>
#include <chrono>
#include <future>
#include <iostream>
#include <thread>
#include <vector>

using servllama::jni_control;

int main() {
    jni_control control;
    assert(!control.prepare(0));
    assert(control.prepare(1));
    assert(!control.prepare(2));
    assert(control.stop(1)); // cancellation before worker entry
    assert(control.enter(1));
    assert(control.stopped(1));
    assert(!control.enter(1));
    assert(!control.finish(1, true)); // cannot abandon a worker already entered
    int calls = 0;
    control.install(1, [&](int) { ++calls; });
    assert(calls == 1);
    assert(control.stop(1)); // idempotent
    assert(calls == 1);
    control.clear(1);
    assert(control.finish(1));
    assert(!control.busy());

    for (uint64_t id = 2; id < 102; ++id) {
        assert(control.prepare(id));
        assert(control.enter(id));
        assert(!control.stop(id - 1));
        assert(!control.stopped(id));
        control.install(id, [&](int) { ++calls; });
        control.clear(id); // captured context can be destroyed after this
        const int before = calls;
        assert(control.stop(id));
        assert(calls == before); // no dangling handler from this/previous runs
        assert(control.finish(id));
    }

    assert(control.prepare(200));
    assert(control.enter(200));
    std::promise<void> entered, release;
    auto release_future = release.get_future().share();
    control.install(200, [&](int) { entered.set_value(); release_future.wait(); });
    auto stopping = std::async(std::launch::async, [&] { return control.stop(200); });
    entered.get_future().wait();
    auto clearing = std::async(std::launch::async, [&] { control.clear(200); });
    assert(clearing.wait_for(std::chrono::milliseconds(20)) == std::future_status::timeout);
    release.set_value();
    assert(stopping.get());
    clearing.get(); // clear waits for the callback before permitting teardown
    assert(control.finish(200));
    assert(control.prepare(201));
    assert(control.finish(201, true));

    std::cout << "JNI control: cancellation, callback lifetime, 100 restarts passed\n";
}
