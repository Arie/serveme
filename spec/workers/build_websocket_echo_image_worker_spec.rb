# typed: false
# frozen_string_literal: true

require "spec_helper"

describe BuildWebsocketEchoImageWorker do
  include_context "image builder sandbox"

  let(:worker) { described_class.new }

  before do
    stub_const("SITE_HOST", "serveme.tf")
    allow(FollowImageBuildWorker).to receive(:perform_async)
  end

  it "requests the build and follows it, keeping the lock" do
    freeze_time do
      worker.perform

      now = Time.current.to_i
      expect(spool_entries).to eq([ "websocket-echo-#{now}.request" ])
      expect(FollowImageBuildWorker).to have_received(:perform_async).with("websocket-echo-#{now}", now)
      expect(lock_owner("websocket-echo")).to eq("websocket-echo-#{now}")
    end
  end

  it "skips when not on the EU region" do
    stub_const("SITE_HOST", "na.serveme.tf")

    worker.perform

    expect(spool_entries).to be_empty
  end

  it "skips when a build is running, leaving its lock alone" do
    ImageBuilder.lock("websocket-echo-1")

    worker.perform

    expect(spool_entries).to be_empty
    expect(lock_owner("websocket-echo")).to eq("websocket-echo-1")
  end

  it "raises and releases the lock when the builder is not installed" do
    FileUtils.rm_rf(File.join(builder_base, "spool"))

    expect { worker.perform }.to raise_error(ImageBuilder::Unavailable)

    expect(lock_owner("websocket-echo")).to be_nil
    expect(FollowImageBuildWorker).not_to have_received(:perform_async)
  end

  it "does not retry" do
    expect(described_class.sidekiq_options["retry"]).to eq(false)
  end
end
