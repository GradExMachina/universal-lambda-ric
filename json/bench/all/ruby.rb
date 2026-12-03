if ENV["BENCH_UPSTREAM"]
  gem "aws_lambda_ric", "= 3.2.1"
  require "aws_lambda_ric/lambda_server"
else
  require_relative "../../../bindings/ruby/ric"
end
require_relative "../../generated/model"
require "json"

def total(d)
  ops = d.fetch("InitialExecutionState").fetch("Operations")
  ops.size + ops.sum { |op| op.key?("StepDetails") ? op["StepDetails"]["Result"].bytesize : 0 }
end

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
end

mode, count, path = ARGV
if ENV["BENCH_UPSTREAM"]
  c = RapidClient.new(ENV.fetch("AWS_LAMBDA_RUNTIME_API"), "ruby")
  count.to_i.times do
    id, resp = c.next_invocation
    c.send_response(request_id: id, response_object: total(JSON.parse(resp.body)).to_s)
  end
elsif mode == "replay"
  c = Fadews::Client.new(ENV.fetch("AWS_LAMBDA_RUNTIME_API"), "ruby")
  begin
    count.to_i.times do
      e = c.poll
      c.respond(e, total(JSON.parse(e.body)).to_s)
    end
  ensure
    c.close
  end
else
  bytes = File.binread(path)
  samples = []
  count.to_i.times do
    t = now
    if mode == "context"
      e = Fadews::Model::LambdaEvent.new(
        JSON.parse("null"), Fadews::Model::Context.from_h(JSON.parse(bytes))
      )
      samples << now - t
      raise unless e.context.identity.identityPoolId == "pool" && e.payload.nil?
    else
      d = JSON.parse(bytes)
      samples << now - t
      if mode == "objects"
        raise unless d[9999]["id"] == 9999
      else
        raise unless total(d) == 41 + 32 * 180226
      end
    end
  end
  puts JSON.generate(samples)
end
