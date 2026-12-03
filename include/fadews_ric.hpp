// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "fadews_ric.h"
#include <memory>
#include <array>
#include <cstdlib>
#include <sys/random.h>
#include <stdexcept>
#include <string>
#include <string_view>

namespace fadews {
inline void check(int status) {
    if (status != RIC_OK)
        throw std::runtime_error("Runtime API error " + std::to_string(status));
}

struct Reply {
    std::string request_id, invocation_id, content_type;
};

// All views borrow the session until the next poll or client destruction.
struct Event {
    RicEvent wire;
    std::string_view header(RicField field) const {
        auto h = wire.fields[field];
        return {h.data, h.len};
    }
    std::string_view body() const { return {wire.prefix.data, wire.prefix.len}; }
    uint64_t deadline_ms() const { return wire.deadline; }
    Reply reply() const {
        return {std::string(header(RIC_REQUEST_ID)), std::string(header(RIC_INVOCATION_ID)),
                "application/json"};
    }
};

class Stream {
    std::unique_ptr<RicStream, decltype(&ric_stream_abort)> ptr;
    friend class Client;
    explicit Stream(RicStream *s) : ptr(s, ric_stream_abort) {}

  public:
    void write(std::string_view bytes) {
        if (!ptr)
            check(RIC_STATE);
        check(ric_stream_write(ptr.get(), bytes.data(), bytes.size()));
    }
    void finish(const char *error_type = nullptr, std::string_view json = {}) {
        if (!ptr)
            check(RIC_STATE);
        check(ric_stream_finish(ptr.release(), error_type, json.data(), json.size()));
    }
};

class Client {
    struct Drop {
        void operator()(RicSession *p) const { ric_release(nullptr, p, false); }
    };
    std::unique_ptr<RicSession, Drop> session;

  public:
    explicit Client(const char *endpoint, const char *agent = "fadews-cpp/0.1") {
        RicPool *p = ric_init(endpoint, agent);
        if (!p)
            check(RIC_INPUT);
        session.reset(ric_acquire(p));
        ric_free(p);
    }
    Client(const Client &) = delete;
    Client &operator=(const Client &) = delete;

    Event poll() {
        Event e{};
        check(ric_next(session.get(), &e.wire, false));
        return e;
    }
    void respond(const Reply &r, std::string_view body) {
        check(ric_post(session.get(), r.request_id.c_str(), body.data(), body.size(),
                       r.content_type.c_str(), r.invocation_id.c_str(), nullptr, nullptr));
    }
    void invocation_error(const Reply &r, std::string_view body, const char *kind,
                          const char *xray = "") {
        check(ric_post(session.get(), r.request_id.c_str(), body.data(), body.size(),
                       "application/json", r.invocation_id.c_str(), xray ? xray : "", kind));
    }
    void init_error(const char *kind, std::string_view body) {
        check(ric_lifecycle_error(session.get(), false, kind, body.data(), body.size()));
    }
    void restore_next() { check(ric_restore_next(session.get())); }
    void restore_error(const char *kind, std::string_view body) {
        check(ric_lifecycle_error(session.get(), true, kind, body.data(), body.size()));
    }
    template <class Before, class After> void snapstart(Before before, After after) {
        const auto init = std::getenv("AWS_LAMBDA_INITIALIZATION_TYPE");
        if (!init || std::string_view(init) != "snap-start")
            return;
        try {
            before();
        } catch (...) {
            init_error("Runtime.BeforeSnapshotError",
                       R"({"errorMessage":"Before snapshot failed"})");
            throw;
        }
        restore_next();
        try {
            std::array<unsigned char, 32> seed;
            if (getrandom(seed.data(), seed.size(), 0) != 32)
                throw std::runtime_error("entropy read");
            after(seed);
        } catch (...) {
            restore_error("Runtime.AfterRestoreError",
                          R"({"errorMessage":"After restore failed"})");
            throw;
        }
    }
    Stream stream(const Reply &r) {
        RicStream *p = nullptr;
        check(ric_stream_open(session.get(), r.request_id.c_str(), r.content_type.c_str(),
                              r.invocation_id.c_str(), &p));
        return Stream(p);
    }
};
} // namespace fadews
