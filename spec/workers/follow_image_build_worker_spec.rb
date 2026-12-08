# typed: false
# frozen_string_literal: true

require "spec_helper"
require "webmock/rspec"

describe FollowImageBuildWorker do
  include_context "image builder sandbox"

  let(:version) { "98765432" }
  let(:build) { CloudImageBuild.create!(version: version, status: "running", started_at: Time.current, current_phase: "building") }
  let(:name) { "tf2-#{build.id}" }
  let(:requested_at) { Time.current.to_i }

  around do |example|
    VCR.turned_off do
      WebMock.allow_net_connect!
      example.run
      WebMock.disable_net_connect!
    end
  end

  before do
    allow(Rails.application.credentials).to receive(:dig).with(:serveme, anything).and_return(nil)
    allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
    allow(DockerHostImagePullWorker).to receive(:perform_async)
    allow(described_class).to receive(:perform_async)
    allow(described_class).to receive(:perform_in)
    ImageBuilder.lock(name)
  end

  define_method(:follow) do |since = requested_at, &while_sleeping|
    worker = described_class.new
    allow(worker).to receive(:sleep) do |seconds|
      travel(seconds)
      while_sleeping&.call
    end
    worker.perform(name, since, build.id)
  end

  define_method(:expect_failed) do |message|
    expect(build.reload.status).to eq("failed")
    expect(build.finished_at).to be_present
    expect(build.current_phase).to be_nil
    expect(build.output).to include("[ERROR]").and include(message)
    expect(lock_owner("tf2")).to be_nil
    expect(DockerHostImagePullWorker).not_to have_received(:perform_async)
  end

  describe "while the build runs" do
    before { builder_result(name, status: "running", log: "step one\n") }

    it "polls every 2 seconds for 60 seconds and re-enqueues itself" do
      worker = described_class.new
      slept = []
      allow(worker).to receive(:sleep) { |seconds| slept << seconds.to_i }

      worker.perform(name, requested_at, build.id)

      expect(slept).to eq([ 2 ] * 30)
      expect(described_class).to have_received(:perform_async).with(name, requested_at, build.id)
      expect(build.reload.status).to eq("running")
      expect(lock_owner("tf2")).to eq(name)
    end

    it "appends only new log, keeping what earlier runs wrote" do
      follow
      builder_result(name, log: "step two\n")
      follow

      expect(build.reload.output).to eq("step one\nstep two\n")
    end

    it "picks up log written between polls" do
      written = false
      follow do
        builder_result(name, log: "late\n") unless written
        written = true
      end

      expect(build.reload.output).to eq("step one\nlate\n")
    end

    it "keeps the output under the cap across runs" do
      build.update_column(:output, "x\n" * (CloudImageBuildOutputStreamer::MAX_BYTES / 2))
      follow

      expect(build.reload.output.bytesize).to be <= CloudImageBuildOutputStreamer::MAX_BYTES
      expect(build.output).to start_with(CloudImageBuildOutputStreamer::TRUNCATION_MARKER)
      expect(build.output).to end_with("step one\n")
    end

    it "stores a log with invalid bytes" do
      builder_result(name, log: "bad \xFF\x00 bytes\n".b)

      follow

      expect(build.reload.output).to include("bad \u{FFFD} bytes")
    end
  end

  describe "on success" do
    before { builder_result(name, status: "succeeded", log: "pushed\n", digest: "sha256:newdigest") }

    it "records the build, queues the pulls and releases the lock" do
      follow

      build.reload
      expect(build.status).to eq("succeeded")
      expect(build.finished_at).to be_present
      expect(build.current_phase).to be_nil
      expect(build.digest).to eq("sha256:newdigest")
      expect(build.output).to include("pushed").and include("Queuing pull on all hosts")
      expect(SiteSetting.get(DockerImagePollWorker::DIGEST_SETTING_KEY)).to eq("sha256:newdigest")
      expect(SiteSetting.get(DockerImageReadiness::VERSION_SETTING_KEY)).to eq(version)
      expect(DockerHostImagePullWorker).to have_received(:perform_async).once
      expect(described_class).not_to have_received(:perform_async)
      expect(lock_owner("tf2")).to be_nil
    end

    it "succeeds without a digest" do
      FileUtils.rm(File.join(builder_base, "results", name, "digest"))

      follow

      expect(build.reload.status).to eq("succeeded")
      expect(build.digest).to be_nil
    end

    it "notifies the other regions, continuing when one fails" do
      allow(Rails.application.credentials).to receive(:dig).with(:serveme, anything).and_return("test-api-key")
      stub_const("SITE_HOST", "serveme.tf")
      stub_request(:post, "https://direct.na.serveme.tf/api/docker_image_updates").to_raise(Faraday::ConnectionFailed.new("nope"))
      stub_request(:post, "https://direct.sea.serveme.tf/api/docker_image_updates").to_return(status: 200)
      stub_request(:post, "https://direct.au.serveme.tf/api/docker_image_updates").to_return(status: 200)

      follow

      %w[sea au].each do |region|
        expect(WebMock).to have_requested(:post, "https://direct.#{region}.serveme.tf/api/docker_image_updates")
          .with { |req| JSON.parse(req.body) == { "digest" => "sha256:newdigest", "version" => version } }
      end
      expect(build.reload.status).to eq("succeeded")
    end

    it "fails the build when queueing the pulls fails" do
      allow(DockerHostImagePullWorker).to receive(:perform_async).and_raise("queue down")

      follow

      expect(build.reload.status).to eq("failed")
      expect(build.output).to include("[ERROR]").and include("queue down")
      expect(lock_owner("tf2")).to be_nil
    end

    it "records a success that arrived long after the time limit" do
      follow(4.hours.ago.to_i)

      expect(build.reload.status).to eq("succeeded")
    end
  end

  it "survives a deploy while the build runs" do
    builder_result(name, status: "running", log: "before deploy\n")

    expect { follow { raise Sidekiq::Shutdown } }.to raise_error(Sidekiq::Shutdown)

    expect(build.reload.status).to eq("running")
    expect(lock_owner("tf2")).to eq(name)

    builder_result(name, status: "succeeded", log: "after deploy\n", digest: "sha256:newdigest")
    follow

    expect(build.reload.status).to eq("succeeded")
    expect(build.output).to start_with("before deploy\nafter deploy\n")
    expect(DockerHostImagePullWorker).to have_received(:perform_async).once
    expect(lock_owner("tf2")).to be_nil
  end

  it "fails the build when the builder reports failure" do
    builder_result(name, status: "failed", log: "no space left\n")

    follow

    expect_failed("failed")
    expect(build.output).to include("no space left")
  end

  describe "a builder that does not answer" do
    before { ImageBuilder.request("tf2", build.id, version: version) }

    it "waits for 30 minutes" do
      follow(28.minutes.ago.to_i)

      expect(build.reload.status).to eq("running")
      expect(spool_entries).to eq([ "#{name}.request" ])
    end

    it "then withdraws the request and fails the build" do
      follow(31.minutes.ago.to_i)

      expect_failed("did not pick up")
      expect(spool_entries).to be_empty
    end

    it "keeps waiting while another build is running" do
      builder_result("caddy-1", status: "running")

      follow(31.minutes.ago.to_i)

      expect(build.reload.status).to eq("running")
      expect(spool_entries).to eq([ "#{name}.request" ])
    end

    it "does not give up in the gap between two builds" do
      builder_result("caddy-1", status: "succeeded")

      follow(31.minutes.ago.to_i) { builder_result(name, status: "running") }

      expect(build.reload.status).to eq("running")
    end

    it "gives up after 3 hours even while another build is running" do
      builder_result("caddy-1", status: "running")

      follow(181.minutes.ago.to_i)

      expect_failed("3 hours")
      expect(spool_entries).to be_empty
    end

    it "gives up on a build still running after 3 hours" do
      builder_result(name, status: "running")
      File.utime(181.minutes.ago.to_time, 181.minutes.ago.to_time, File.join(ImageBuilder.base, "results", name, "status"))

      follow(182.minutes.ago.to_i)

      expect_failed("3 hours")
    end

    it "counts the 3 hours of a queued build from when it started" do
      builder_result(name, status: "running")

      follow(181.minutes.ago.to_i)

      expect(build.reload.status).to eq("running")
    end
  end

  describe "an unexpected error while polling" do
    before { allow(ImageBuilder).to receive(:status).and_raise(Errno::EACCES) }

    it "keeps following" do
      expect { follow }.not_to raise_error

      expect(described_class).to have_received(:perform_in).with(anything, name, requested_at, build.id)
      expect(build.reload.status).to eq("running")
      expect(lock_owner("tf2")).to eq(name)
    end

    it "gives up after 3 hours" do
      follow(181.minutes.ago.to_i)

      expect_failed("Permission denied")
      expect(described_class).not_to have_received(:perform_in)
    end

    it "gives up when it cannot re-enqueue itself" do
      allow(described_class).to receive(:perform_in).and_raise("redis down")

      follow

      expect_failed("Permission denied")
    end
  end

  it "keeps following when the database fails" do
    allow(CloudImageBuild).to receive(:find_by).and_raise(ActiveRecord::ConnectionNotEstablished)

    expect { follow }.not_to raise_error

    expect(described_class).to have_received(:perform_in)
    expect(lock_owner("tf2")).to eq(name)
  end

  it "ignores a finished build, releasing a lock left behind" do
    build.update!(status: "succeeded", finished_at: Time.current)
    builder_result(name, status: "succeeded")

    follow

    expect(DockerHostImagePullWorker).not_to have_received(:perform_async)
    expect(described_class).not_to have_received(:perform_async)
    expect(lock_owner("tf2")).to be_nil
  end

  it "does not release a lock another build owns" do
    ImageBuilder.unlock(name)
    ImageBuilder.lock("tf2-0")
    builder_result(name, status: "failed")

    follow

    expect(lock_owner("tf2")).to eq("tf2-0")
  end

  describe "without a build record" do
    let(:name) { "caddy-1700000000" }

    define_method(:follow_service) do
      worker = described_class.new
      allow(worker).to receive(:sleep) { |seconds| travel(seconds) }
      worker.perform(name, requested_at)
    end

    it "releases the lock on success" do
      builder_result(name, status: "succeeded")

      follow_service

      expect(lock_owner("caddy")).to be_nil
      expect(DockerHostImagePullWorker).not_to have_received(:perform_async)
    end

    it "raises with the last 50 log lines on failure" do
      builder_result(name, status: "failed", log: (1..60).map { |i| "line #{i}\n" }.join)

      expect { follow_service }.to raise_error(FollowImageBuildWorker::BuildFailed) { |error|
        expect(error.message).to include(name).and include("line 11\n").and include("line 60\n")
        expect(error.message).not_to include("line 10\n")
      }
      expect(lock_owner("caddy")).to be_nil
    end

    it "re-enqueues itself without a build id" do
      builder_result(name, status: "running")

      follow_service

      expect(described_class).to have_received(:perform_async).with(name, requested_at, nil)
    end
  end

  it "does not retry" do
    expect(described_class.sidekiq_options["retry"]).to eq(false)
  end
end
