require_relative "../generated/model"
require "json"
event = Fadews::Model::LambdaEvent.from_h(JSON.parse(File.read("json/tests/event.json")))
raise unless event.context.identity.identityPoolId == "pool"
raise unless event.context.invocation_id == "attempt"
raise unless event.context.client_context.custom["hello"] == "world"
raise unless event.payload == [1, 2, 3]
