require "fiddle/import"

module AwsEvents
  extend Fiddle::Importer
  dlload File.expand_path("../../dist/events/libuniversal_ric_events.so", __dir__)
  extern "int ric_event_check(const void*, size_t, const void*, size_t)"

  def self.check(model, payload)
    ric_event_check(model, model.bytesize, payload, payload.bytesize)
  end
end
