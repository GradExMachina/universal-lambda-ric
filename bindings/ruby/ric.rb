# SPDX-License-Identifier: Apache-2.0
require "fiddle/import"

module Fadews
  module Native
    extend Fiddle::Importer
    dlload File.expand_path("../../dist/libfadews_ric_ffi.so", __dir__)
    extern "void* ric_init(char*, char*)"
    extern "void* ric_acquire(void*)"
    extern "void ric_free(void*)"
    extern "void ric_release(void*, void*, char)"
    extern "int ric_poll(void*)"
    extern "char* ric_view(void*, int, size_t*)"
    extern "int ric_post(void*, char*, char*, size_t, char*, char*, char*, char*)"
    extern "int ric_restore_next(void*)"
    extern "int ric_lifecycle_error(void*, char, char*, char*, size_t)"
    extern "int ric_stream_open(void*, char*, char*, char*, void**)"
    extern "int ric_stream_write(void*, char*, size_t)"
    extern "int ric_stream_finish(void*, char*, char*, size_t)"
    extern "void ric_stream_abort(void*)"
  end
  private_constant :Native

  Event = Data.define(:body, :deadline, :request_id, :trace, :arn, :context,
                      :identity, :tenant, :content_type, :invocation_id)

  class Handle
    def initialize(ptr)
      @ptr = ptr
      @lock = Mutex.new
    end

    private

    def initialize_copy(_)
      raise TypeError, "handles cannot be copied"
    end

    def text(value)
      str = String(value).b
      raise ArgumentError, "NUL in text" if str.include?("\0")
      str << "\0"
    end

    def check(code)
      raise IOError, "Runtime API error #{code}" unless code.zero?
    end

    def use
      @lock.synchronize do
        raise IOError, "closed handle" unless @ptr
        yield @ptr
      end
    end
  end

  class Client < Handle
    def initialize(endpoint, agent)
      pool = Native.ric_init(text(endpoint), text(agent))
      raise ArgumentError, "invalid endpoint or agent" if pool.null?
      begin
        super(Native.ric_acquire(pool))
      ensure
        Native.ric_free(pool)
      end
    end

    def close
      @lock.synchronize do
        Native.ric_release(0, @ptr, 0) if @ptr
        @ptr = nil
      end
    end

    def poll
      use do |p|
        check Native.ric_poll(p)
        length = [0].pack("J")
        fields = (-1..8).map do |field|
          ptr = Native.ric_view(p, field, length)
          n = length.unpack1("J")
          n.zero? ? "".b : ptr.to_s(n)
        end
        Event.new(*fields)
      end
    end

    def respond(event, body, content_type = "application/json")
      post(event, body, content_type, 0, 0)
    end

    def invocation_error(event, json, kind, trace = "")
      post(event, json, "application/json", text(trace), text(kind))
    end

    def snapstart(before, after)
      return unless ENV["AWS_LAMBDA_INITIALIZATION_TYPE"] == "snap-start"
      begin
        before.call
      rescue StandardError
        init_error("Runtime.BeforeSnapshotError", '{"errorMessage":"Before snapshot failed"}')
        raise
      end
      restore_next
      begin
        seed = File.binread("/dev/urandom", 32)
        raise IOError, "short entropy read" unless seed.bytesize == 32
        after.call(seed)
      rescue StandardError
        restore_error("Runtime.AfterRestoreError", '{"errorMessage":"After restore failed"}')
        raise
      end
    end

    def restore_next
      use { |p| check Native.ric_restore_next(p) }
    end

    def init_error(kind, json)
      lifecycle(0, kind, json)
    end

    def restore_error(kind, json)
      lifecycle(1, kind, json)
    end

    # Finish explicitly. Leaving the block with a live handle aborts it.
    def stream(event, content_type)
      out = [0].pack("J")
      use do |p|
        check Native.ric_stream_open(p, text(event.request_id), text(content_type),
                                     text(event.invocation_id), out)
      end
      stream = Stream.new(out.unpack1("J"))
      begin
        yield stream
      ensure
        stream.abort
      end
    end

    private

    def post(event, body, content_type, trace, kind)
      body = body.b
      use do |p|
        check Native.ric_post(p, text(event.request_id), body, body.bytesize,
                              text(content_type), text(event.invocation_id), trace, kind)
      end
    end

    def lifecycle(restore, kind, json)
      json = json.b
      use { |p| check Native.ric_lifecycle_error(p, restore, text(kind), json, json.bytesize) }
    end
  end

  class Stream < Handle
    def write(body)
      body = body.b
      use { |p| check Native.ric_stream_write(p, body, body.bytesize) }
    end

    def finish(kind = nil, json = "")
      error = kind.nil? ? 0 : text(kind)
      json = json.b
      use do |p|
        @ptr = nil
        check Native.ric_stream_finish(p, error, json, json.bytesize)
      end
    end

    def abort
      @lock.synchronize do
        Native.ric_stream_abort(@ptr) if @ptr
        @ptr = nil
      end
    end
  end
  private_constant :Handle, :Stream
end
