require_relative "../../bindings/ruby/ric"

c = Fadews::Client.new(ENV.fetch("AWS_LAMBDA_RUNTIME_API"), "ruby")
n, chunks = ARGV.map(&:to_i)
begin
  n.times do
    e = c.poll
    if chunks.zero?
      c.respond(e, e.body, e.content_type)
    else
      c.stream(e, e.content_type) do |s|
        chunks.times { s.write(e.body) }
        s.finish
      end
    end
  end
ensure
  c.close
end
