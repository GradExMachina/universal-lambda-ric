#define FADEWS_NLOHMANN_MODEL
#include "model.hpp"
#include <cassert>
#include <fstream>
#include <vector>

int main() {
    std::ifstream in("json/tests/event.json");
    auto event = nlohmann::json::parse(in).get<fadews::model::LambdaEvent<std::vector<int>>>();
    assert(event.context.identity->identityPoolId == "pool");
    assert(event.context.invocation_id == "attempt");
    assert(event.context.client_context->custom.at("hello") == "world");
    assert(event.payload.size() == 3 && event.payload[1] == 2);
}
