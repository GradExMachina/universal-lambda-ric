#define FADEWS_NLOHMANN_MODEL
#include "model.hpp"
#ifdef UPSTREAM
#include <aws/lambda-runtime/runtime.h>
#else
#include "fadews_ric.hpp"
#endif
#include <cassert>
#include <chrono>
#include <cstdlib>
#include <fstream>
#include <iostream>
using nlohmann::json;
using Clock = std::chrono::steady_clock;

size_t total(const json &d) {
    auto &ops = d.at("InitialExecutionState").at("Operations");
    size_t n = ops.size();
    for (auto &op : ops)
        if (op.contains("StepDetails"))
            n += op.at("StepDetails").at("Result").get_ref<const std::string &>().size();
    return n;
}
int main(int argc, char **argv) {
    if (argc < 3)
        return 1;
    const std::string mode(argv[1]);
    int n = std::stoi(argv[2]);
    if (mode == "replay") {
#ifdef UPSTREAM
        aws::lambda_runtime::runtime c(std::getenv("AWS_LAMBDA_RUNTIME_API"));
        for (int i = 0; i < n; ++i) {
            auto outcome = c.get_next();
            if (!outcome.is_success()) return 1;
            const auto &event = outcome.get_result();
            auto d = json::parse(event.payload);
            auto response = aws::lambda_runtime::invocation_response::success(
                std::to_string(total(d)), "application/json");
            if (!c.post_success(event.request_id, response).is_success()) return 1;
        }
#else
        fadews::Client c(std::getenv("AWS_LAMBDA_RUNTIME_API"));
        for (int i = 0; i < n; ++i) {
            auto event = c.poll();
            auto d = json::parse(event.body());
            c.respond(event.reply(), std::to_string(total(d)));
        }
#endif
        return 0;
    }
    if (argc != 4)
        return 1;
    std::ifstream in(argv[3]);
    std::string bytes((std::istreambuf_iterator<char>(in)), {});
    auto ns = [](Clock::time_point t) {
        return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - t).count();
    };
    std::vector<long long> samples;
    for (int i = 0; i < n; ++i) {
        auto t = Clock::now();
        if (mode == "context") {
            fadews::model::LambdaEvent<json> e{json::parse("null"),
                                               json::parse(bytes).get<fadews::model::Context>()};
            samples.push_back(ns(t));
            assert(e.context.identity->identityPoolId == "pool" && e.payload.is_null());
        } else {
            auto d = json::parse(bytes);
            samples.push_back(ns(t));
            if (mode == "objects") {
                assert(d.at(9999).at("id") == 9999);
            } else {
                assert(total(d) == 41 + 32 * 180226);
            }
        }
    }
    std::cout << json(samples) << std::endl;
}
