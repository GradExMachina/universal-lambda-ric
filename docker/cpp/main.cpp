#include "run.hpp"
#include <nlohmann/json.hpp>

using namespace aws::lambda_runtime;

invocation_response handler(invocation_request const& req) {
    auto event = nlohmann::json::parse(req.payload);
    const auto& value = event.at("value").get_ref<const std::string&>();
    if (value == "fail") return invocation_response::failure("fixture failure", "FixtureError");
    nlohmann::json result = {{"id", req.request_id}, {"n", value.size()}};
    return invocation_response::success(result.dump(), "application/json");
}

int main() { fadews::run_handler(handler); }
