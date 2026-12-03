require_relative "../../bindings/ruby/ric"

client = Fadews::Client.new(ENV.fetch("AWS_LAMBDA_RUNTIME_API"), "ruby")
begin
  if (mode = ENV["SNAP_TEST"])
    client.snapstart(lambda {
      puts "before"
      raise mode if mode == "before"
    }, lambda { |seed|
      raise unless seed.bytesize == 32
      puts "after #{seed[0, 8].unpack1("H*")}"
      raise mode if mode == "after"
    })
    puts "ready"
    exit
  end
  client.init_error("Init", "{}")
  client.restore_next
  client.restore_error("Restore", "{}")
  (1..4).each do |i|
    e = client.poll
    raise unless e.tenant == "tenant" && e.deadline == "1900000000000"
    raise unless e.trace == "trace-123"
    raise unless e.arn == "arn:example"
    raise unless e.context == "context"
    raise unless e.identity == "identity"
    case i
    when 1 then client.respond(e, e.body, e.content_type)
    when 2 then client.invocation_error(e, "{}", "Handler", "trace")
    else
      client.stream(e, e.content_type) do |s|
        s.write("first")
        raise unless $stdin.read(1) == "y"
        if i == 3
          s.write("")
          4.times { s.write(e.body) }
          s.finish
        else
          s.finish("Midstream", "{}")
        end
      end
    end
  end
ensure
  client.close
end
