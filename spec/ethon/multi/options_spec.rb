# frozen_string_literal: true
require 'spec_helper'

describe Ethon::Multi::Options do
  let(:multi) { Ethon::Multi.new }

  it "uses CURLMOPT_MAX_TOTAL_CONNECTIONS" do
    expect(Ethon::Curl.multi_options(nil)[:max_total_connections][:opt]).to eq(13)
  end

  describe "callback retention" do
    it "keeps callbacks alive until the native handle is cleaned up" do
      callback = proc { :ok }
      multi.socketfunction = callback
      address = multi.handle.address

      expect(Ethon::Curl::MultiHandle.callbacks[address][:socketfunction]).to be(callback)

      multi.cleanup

      expect(Ethon::Curl::MultiHandle.callbacks).not_to have_key(address)
    end

    [:socketfunction, :timerfunction].each do |name|
      it "retains #{name}" do
        callback = proc { :ok }

        multi.public_send("#{name}=", callback)

        expect(multi.instance_variable_get(:@procs)[name]).to be(callback)
      end

      it "removes #{name} when set to nil" do
        multi.public_send("#{name}=", proc { :ok })

        multi.public_send("#{name}=", nil)

        expect(multi.instance_variable_get(:@procs)).not_to have_key(name)
      end
    end
  end

  [
    :maxconnects, :pipelining, :socketdata, :socketfunction,
    :timerdata, :timerfunction, :max_total_connections,
    :max_concurrent_streams, :max_host_connections,
    :max_pipeline_length, :content_length_penalty_size,
    :chunk_length_penalty_size
  ].each do |name|
    describe "#{name}=" do
      it "responds_to" do
        expect(multi).to respond_to("#{name}=")
      end

      it "sets option" do
        expect(Ethon::Curl).to receive(:set_option).with(name, anything, anything, anything)
        multi.method("#{name}=").call(1)
      end
    end
  end

  context "socket_action mode" do
    let(:multi) { Ethon::Multi.new(execution_mode: :socket_action) }

    describe "#socketfunction callbacks" do
      it "allows multi_code return values" do
        calls = []
        multi.socketfunction = proc do |handle, sock, what, userp, socketp|
          calls << what
          :ok
        end

        easy = Ethon::Easy.new
        easy.url = "http://127.0.0.1:3001/?delay=0.2"
        multi.add(easy)
        expect(calls).to eq([])
        5.times do
          multi.socket_action
          break unless calls.empty?
          sleep 0.1
        end
        expect(calls.last).to eq(:in).or(eq(:out))
        multi.delete(easy)
        expect(calls.last).to eq(:remove)
      end

      it "allows integer return values (compatibility)" do
        called = false
        multi.socketfunction = proc do |handle, sock, what, userp, socketp|
          called = true
          0
        end

        easy = Ethon::Easy.new
        easy.url = "http://127.0.0.1:3001/?delay=0.2"
        multi.add(easy)
        5.times do
          multi.socket_action
          break if called
          sleep 0.1
        end
        multi.delete(easy)

        expect(called).to be_truthy
      end

      it "errors on invalid return codes" do
        called = false
        multi.socketfunction = proc do |handle, sock, what, userp, socketp|
          called = true
          "hi"
        end

        easy = Ethon::Easy.new
        easy.url = "http://127.0.0.1:3001/?delay=0.2"
        multi.add(easy)
        expect {
          5.times do
            multi.socket_action
            break if called
            sleep 0.1
          end
        }.to raise_error(ArgumentError)
        expect { multi.delete(easy) }.to raise_error(ArgumentError)
      ensure
        multi.socketfunction = proc { 0 }
        multi.delete(easy) if multi.easy_handles.include?(easy)
      end
    end
  end

  describe "#timerfunction callbacks" do
    it "allows multi_code return values" do
      calls = []
      multi.timerfunction = proc do |handle, timeout_ms, userp|
        calls << timeout_ms
        :ok
      end

      easy = Ethon::Easy.new
      easy.url = "http://127.0.0.1:3001/?delay=0.2"
      multi.add(easy)
      expect(calls.last).to be >= 0 # adds an immediate timeout

      # Removing a handle no longer reports a cancelled timer on every
      # libcurl version, so let a request finish to see the -1.
      multi.perform
      expect(calls.last).to eq(-1) # cancels the timer
    ensure
      multi.delete(easy) if easy
    end

    it "allows integer return values (compatibility)" do
      called = false
      multi.timerfunction = proc do |handle, timeout_ms, userp|
        called = true
        0
      end

      easy = Ethon::Easy.new
      easy.url = "http://127.0.0.1:3001/?delay=0.2"
      multi.add(easy)
      multi.perform
      multi.delete(easy)

      expect(called).to be_truthy
    end

    it "errors on invalid return codes" do
      multi.timerfunction = proc do |handle, timeout_ms, userp|
        "hi"
      end

      easy = Ethon::Easy.new
      easy.url = "http://127.0.0.1:3001/?delay=0.2"
      expect { multi.add(easy) }.to raise_error(ArgumentError)
    ensure
      multi.timerfunction = proc { 0 }
      Ethon::Curl.multi_remove_handle(multi.handle, easy.handle)
    end
  end

  describe "#pipelining=" do
    it "maps true to 1" do
      expect(Ethon::Curl).to receive(:set_option).with(:pipelining, 1, anything, :multi)

      multi.pipelining = true
    end

    it "maps false to 0" do
      expect(Ethon::Curl).to receive(:set_option).with(:pipelining, 0, anything, :multi)

      multi.pipelining = false
    end

    it "rejects invalid values" do
      expect { multi.pipelining = :multiplex }.to raise_error(Ethon::Errors::InvalidValue)
    end
  end

  describe "default maxconnects" do
    let(:easies) { Array.new(2) { Ethon::Easy.new } }

    after do
      multi.easy_handles.each { |easy| multi.delete(easy) }
      multi.cleanup
    end

    def track_maxconnects
      values = []
      allow(Ethon::Curl).to receive(:set_option).and_wrap_original do |original, option, value, *rest|
        values << value if option == :maxconnects
        original.call(option, value, *rest)
      end
      values
    end

    it "uses twice the high-water mark of attached handles" do
      values = track_maxconnects

      easies.each { |easy| multi.add(easy) }
      easies.each { |easy| multi.delete(easy) }

      expect(values).to eq([2, 4])
    end

    it "does not shrink when handles are detached" do
      values = track_maxconnects
      third = Ethon::Easy.new

      easies.each { |easy| multi.add(easy) }
      multi.delete(easies.first)
      multi.add(third)

      expect(values).to eq([2, 4])
    ensure
      multi.delete(third) if third && multi.easy_handles.include?(third)
    end

    it "does not override an explicit maxconnects" do
      explicit = Ethon::Multi.new(:maxconnects => 7)
      easy = Ethon::Easy.new

      expect(Ethon::Curl).not_to receive(:set_option).with(:maxconnects, anything, anything, :multi)

      explicit.add(easy)
    ensure
      explicit.delete(easy) if explicit && explicit.easy_handles.include?(easy)
      explicit.cleanup
    end
  end

  describe "#value_for" do
    context "when option in bool" do
      context "when value true" do
        let(:value) { true }

        it "returns 1" do
          expect(multi.method(:value_for).call(value, :bool)).to eq(1)
        end
      end

      context "when value false" do
        let(:value) { false }

        it "returns 0" do
          expect(multi.method(:value_for).call(value, :bool)).to eq(0)
        end
      end
    end


    context "when value in int" do
      let(:value) { "2" }

      it "returns value casted to int" do
        expect(multi.method(:value_for).call(value, :int)).to eq(2)
      end
    end

    context "when value in unspecific_options" do
      context "when value a string" do
        let(:value) { "www.example.\0com" }

        it "returns zero byte escaped string" do
          expect(multi.method(:value_for).call(value, nil)).to eq("www.example.\\0com")
        end
      end

      context "when value not a string" do
        let(:value) { 1 }

        it "returns value" do
          expect(multi.method(:value_for).call(value, nil)).to eq(1)
        end
      end
    end
  end
end
