def handler(event:, context:)
  raise "fixture failure" if event['value'] == 'fail'
  { id: context.aws_request_id, n: event['value'].length }
end

module LambdaHooks
  def self.before_snapshot = (@paused = true)
  def self.after_restore(seed)
    raise 'invalid restore' unless @paused && seed.bytesize == 32
  end
end
