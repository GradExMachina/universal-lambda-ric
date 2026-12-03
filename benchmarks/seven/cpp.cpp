#include "fadews_ric.hpp"
#include <cstdlib>

int main(int argc, char **argv) {
    if (argc != 3) return 1;
    fadews::Client c(std::getenv("AWS_LAMBDA_RUNTIME_API"));
    const int n = std::stoi(argv[1]), chunks = std::stoi(argv[2]);
    for (int i = 0; i < n; ++i) {
        auto e = c.poll();
        auto r = e.reply();
        r.content_type = e.header(RIC_CONTENT_TYPE);
        if (!chunks) c.respond(r, e.body());
        else {
            auto s = c.stream(r);
            for (int j = 0; j < chunks; ++j) s.write(e.body());
            s.finish();
        }
    }
}
