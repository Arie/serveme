# typed: false
# frozen_string_literal: true

require "spec_helper"

describe ImageBuilder do
  include_context "image builder sandbox"

  define_method(:spooled) do |file|
    File.read(File.join(builder_base, "spool", file))
  end

  describe ".request" do
    it "writes a tf2 request and returns its name" do
      name = described_class.request("tf2", 42, version: "12345678", no_cache: true)

      expect(name).to eq("tf2-42")
      expect(spool_entries).to eq([ "tf2-42.request" ])
      expect(spooled("tf2-42.request")).to eq("version=12345678\nno_cache=1\nforce_pull=0\n")
    end

    it "leaves the version out for the other images" do
      described_class.request("websocket-echo", 7, force_pull: true)

      expect(spooled("websocket-echo-7.request")).to eq("no_cache=0\nforce_pull=1\n")
    end

    it "renames a hidden temporary file into place" do
      expect(File).to receive(:rename)
        .with(File.join(builder_base, "spool", ".caddy-7.tmp"), File.join(builder_base, "spool", "caddy-7.request"))
        .and_call_original

      described_class.request("caddy", 7)
    end

    it "raises Unavailable when the spool is missing" do
      FileUtils.rm_rf(File.join(builder_base, "spool"))

      expect { described_class.request("caddy", 7) }.to raise_error(ImageBuilder::Unavailable, /spool/)
    end
  end

  describe ".status and .busy?" do
    it "is nil before the builder picks the request up" do
      expect(described_class.status("tf2-1")).to be_nil
      expect(described_class).not_to be_busy
    end

    it "reads the status and is busy while anything is running" do
      builder_result("tf2-1", status: "succeeded")
      builder_result("caddy-2", status: "running")

      expect(described_class.status("tf2-1")).to eq("succeeded")
      expect(described_class).to be_busy
    end

    it "ignores a running status older than the build timeout" do
      builder_result("tf2-1", status: "running")
      status = File.join(builder_base, "results", "tf2-1", "status")

      File.utime(Time.now, Time.now - 3.hours + 1.minute, status)
      expect(described_class).to be_busy

      File.utime(Time.now, Time.now - 3.hours - 1.minute, status)
      expect(described_class).not_to be_busy
    end

    it "is not busy when every build finished" do
      builder_result("tf2-1", status: "failed")

      expect(described_class).not_to be_busy
    end
  end

  describe ".digest" do
    it "returns the sha256 string" do
      builder_result("tf2-1", digest: "sha256:abc")

      expect(described_class.digest("tf2-1")).to eq("sha256:abc")
    end

    it "is nil when absent" do
      expect(described_class.digest("tf2-1")).to be_nil
    end
  end

  describe ".log_from" do
    it "returns only what was added since the offset" do
      builder_result("tf2-1", log: "one\n")
      text, offset = described_class.log_from("tf2-1", 0)
      builder_result("tf2-1", log: "two\n")

      expect([ text, offset ]).to eq([ "one\n", 4 ])
      expect(described_class.log_from("tf2-1", offset)).to eq([ "two\n", 8 ])
    end

    it "returns nothing without a log" do
      expect(described_class.log_from("tf2-1", 0)).to eq([ "", 0 ])
    end

    it "holds back a character split by the read" do
      euro = "€".b
      builder_result("tf2-1", log: "a".b + euro[0, 2])

      expect(described_class.log_from("tf2-1", 0)).to eq([ "a", 1 ])

      builder_result("tf2-1", log: euro[2])
      expect(described_class.log_from("tf2-1", 1)).to eq([ "€", 4 ])
    end

    it "returns valid UTF-8 without NUL bytes for arbitrary bytes" do
      builder_result("tf2-1", log: "a\xFF\x00b\n".b)

      text, offset = described_class.log_from("tf2-1", 0)

      expect(text).to be_valid_encoding
      expect(text.encoding).to eq(Encoding::UTF_8)
      expect(text).to eq("a\u{FFFD}b\n")
      expect(offset).to eq(5)
    end

    it "reads a big log in chunks that join up again" do
      log = "é" * ImageBuilder::LOG_CHUNK
      builder_result("tf2-1", log: log.b)
      read = +""
      offset = 0
      loop do
        text, next_offset = described_class.log_from("tf2-1", offset)
        break if next_offset == offset

        read << text
        offset = next_offset
      end

      expect(read).to eq(log)
    end
  end

  describe ".withdraw" do
    it "removes a waiting request" do
      described_class.request("caddy", 7)
      described_class.withdraw("caddy-7")

      expect(spool_entries).to be_empty
    end

    it "does nothing when the request is gone" do
      expect { described_class.withdraw("caddy-7") }.not_to raise_error
    end
  end

  describe ".lock and .unlock" do
    it "is taken by one request at a time, and again by its owner" do
      expect(described_class.lock("tf2-1")).to be(true)
      expect(described_class.lock("tf2-2")).to be(false)
      expect(described_class.lock("tf2-1")).to be(true)
      expect(described_class.lock("caddy-2")).to be(true)
    end

    it "is only released by its owner" do
      described_class.lock("tf2-1")
      described_class.unlock("tf2-2")
      expect(lock_owner("tf2")).to eq("tf2-1")

      described_class.unlock("tf2-1")
      expect(lock_owner("tf2")).to be_nil
    end

    it "expires after four hours" do
      described_class.lock("websocket-echo-1")

      ttl = Sidekiq.redis { |conn| conn.ttl("build_websocket_echo_image") }
      expect(ttl).to be_within(5).of(4.hours.to_i)
    end
  end

  describe "with the builder script" do
    define_method(:run_builder) do
      HostHelperRunner.run("config/image_builder/serveme-builder", base: builder_base, outputs: {
        /\Adocker create / => "context-container\n",
        /\Adocker inspect / => "serveme/tf2-cloud-server@sha256:abc\n"
      })
    end

    it "agrees on the request and result formats" do
      names = [
        described_class.request("tf2", 42, version: "12345678", no_cache: true, force_pull: true),
        described_class.request("caddy", 43),
        described_class.request("websocket-echo", 44)
      ]

      run_builder

      expect(names.map { |name| described_class.status(name) }).to eq([ "succeeded" ] * 3)
      expect(described_class.digest("tf2-42")).to eq("sha256:abc")
      expect(described_class.log_from("tf2-42", 0).first).to include("$ docker push serveme/tf2-cloud-server:12345678")
      expect(spool_entries).to be_empty
    end
  end
end
