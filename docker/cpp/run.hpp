#pragma once
#include "fadews_ric.hpp"
#include <aws/lambda-runtime/runtime.h>

namespace fadews {
template <class Handler, class Before, class After>
void run_handler(Handler handler, Before before, After after) {
    using namespace aws::lambda_runtime;
    Client client(std::getenv("AWS_LAMBDA_RUNTIME_API"));
    client.snapstart(before, after);
    for (;;) {
        auto event = client.poll();
        auto reply = event.reply();
        invocation_request req;
        req.payload = event.body();
        req.request_id = reply.request_id;
        req.invocation_id = reply.invocation_id;
        req.xray_trace_id = event.header(RIC_TRACE);
        req.function_arn = event.header(RIC_ARN);
        req.tenant_id = event.header(RIC_TENANT);
        req.content_type = event.header(RIC_CONTENT_TYPE);
        req.cognito_identity = event.header(RIC_IDENTITY);
        req.client_context = event.header(RIC_CONTEXT);
        req.deadline = std::chrono::system_clock::time_point(std::chrono::milliseconds(event.deadline_ms()));
        setenv("_X_AMZN_TRACE_ID", req.xray_trace_id.c_str(), 1);
        auto result = [&] {
            try {
                return handler(req);
            } catch (const std::exception& e) {
                return invocation_response::failure(e.what(), "Exception");
            }
        }();
        if (result.is_success()) {
            reply.content_type = result.get_content_type();
            client.respond(reply, result.get_payload());
        } else {
            client.invocation_error(reply, result.get_payload(), "Cpp.Error", result.get_xray_response().c_str());
        }
    }
}

template <class Handler> void run_handler(Handler handler) {
    run_handler(handler, [] {}, [](auto) {});
}
}
