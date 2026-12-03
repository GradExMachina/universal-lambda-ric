// SPDX-License-Identifier: Apache-2.0
#include "fadews_ric.hpp"
#include <cassert>
#include <cstdlib>
#include <iostream>

int main() {
    fadews::Client client(std::getenv("AWS_LAMBDA_RUNTIME_API"));
    if (const char* test = std::getenv("SNAP_TEST")) {
        const std::string mode(test);
        try {
            client.snapstart([&] {
                std::cout << "before\n";
                if (mode == "before") throw std::runtime_error(mode);
            }, [&](auto seed) {
                assert(seed.size() == 32);
                std::cout << "after";
                for (int i = 0; i < 8; ++i) std::cout << ' ' << +seed[i];
                std::cout << '\n';
                if (mode == "after") throw std::runtime_error(mode);
            });
        } catch (const std::exception&) { return 1; }
        std::cout << "ready\n";
        return 0;
    }
    client.init_error("Init", "{}");
    client.restore_next();
    client.restore_error("Restore", "{}");
    for (int attempt = 1; attempt <= 4; attempt++) {
        const auto e = client.poll();
        assert(e.header(RIC_TENANT) == "tenant");
        assert(e.deadline_ms() == 1900000000000);
        assert(e.header(RIC_TRACE) == "trace-123");
        assert(e.header(RIC_ARN) == "arn:example");
        assert(e.header(RIC_CONTEXT) == "context");
        assert(e.header(RIC_IDENTITY) == "identity");
        auto reply = e.reply();
        reply.content_type = e.header(RIC_CONTENT_TYPE);
        switch (attempt) {
        case 1:
            client.respond(reply, e.body());
            break;
        case 2:
            client.invocation_error(reply, "{}", "Handler", "trace");
            break;
        default:
            auto stream = client.stream(reply);
            stream.write("first");
            if (std::cin.get() == EOF)
                return 1;
            if (attempt == 3) {
                stream.write("");
                for (int i = 0; i < 4; i++)
                    stream.write(e.body());
                stream.finish();
            } else {
                stream.finish("Midstream", "{}");
            }
        }
    }
}
