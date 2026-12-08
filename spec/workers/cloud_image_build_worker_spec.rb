# typed: false
# frozen_string_literal: true

require "spec_helper"

describe CloudImageBuildWorker do
  include_context "image builder sandbox"

  let(:worker) { described_class.new }
  let(:version) { "98765432" }
  let(:build) { CloudImageBuild.create!(version: version) }
  let(:name) { "tf2-#{build.id}" }

  before do
    stub_const("SITE_HOST", "serveme.tf")
    allow(Turbo::StreamsChannel).to receive(:broadcast_append_to)
    allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
    allow(FollowImageBuildWorker).to receive(:perform_async)
  end

  define_method(:request_body) do
    File.read(File.join(builder_base, "spool", "#{name}.request"))
  end

  it "requests the build, follows it and keeps the lock" do
    freeze_time do
      worker.perform(build.id)

      expect(FollowImageBuildWorker).to have_received(:perform_async).with(name, Time.current.to_i, build.id)
    end
    expect(request_body).to eq("version=#{version}\nno_cache=0\nforce_pull=0\n")
    expect(build.reload).to have_attributes(status: "running", current_phase: "building", finished_at: nil)
    expect(build.started_at).to be_present
    expect(lock_owner("tf2")).to eq(name)
  end

  it "passes the build options" do
    build.update!(no_cache: true, force_pull: true)

    worker.perform(build.id)

    expect(request_body).to include("no_cache=1\n").and include("force_pull=1\n")
  end

  it "does nothing outside the EU" do
    stub_const("SITE_HOST", "na.serveme.tf")

    worker.perform(build.id)

    expect(spool_entries).to be_empty
  end

  it "skips already finished builds" do
    build.update!(status: "succeeded", finished_at: Time.current)

    worker.perform(build.id)

    expect(spool_entries).to be_empty
  end

  it "marks a second build skipped_locked while one is running" do
    first = CloudImageBuild.create!(version: version)
    worker.perform(first.id)

    described_class.new.perform(build.id)

    build.reload
    expect(build.status).to eq("skipped_locked")
    expect(build.finished_at).to be_present
    expect(build.output).to include("Another build was already running")
    expect(spool_entries).to eq([ "tf2-#{first.id}.request" ])
    expect(lock_owner("tf2")).to eq("tf2-#{first.id}")
  end

  it "carries on when run again after being interrupted with the lock held" do
    ImageBuilder.lock(name)

    worker.perform(build.id)

    expect(build.reload.status).to eq("running")
    expect(FollowImageBuildWorker).to have_received(:perform_async)
  end

  it "fails the build with a message when the builder is not installed" do
    FileUtils.rm_rf(File.join(builder_base, "spool"))

    expect { worker.perform(build.id) }.not_to raise_error

    expect(build.reload.status).to eq("failed")
    expect(build.output).to include("[ERROR]").and include("spool")
    expect(FollowImageBuildWorker).not_to have_received(:perform_async)
    expect(lock_owner("tf2")).to be_nil
  end

  it "withdraws the request when it cannot be followed" do
    allow(FollowImageBuildWorker).to receive(:perform_async).and_raise("redis down")

    worker.perform(build.id)

    expect(build.reload.status).to eq("failed")
    expect(spool_entries).to be_empty
    expect(lock_owner("tf2")).to be_nil
  end

  context "with an implausible TF2 version" do
    let(:version) { "0" }

    it "refuses to build" do
      worker.perform(build.id)

      expect(build.reload.status).to eq("failed")
      expect(build.output).to include("Implausible TF2 version")
      expect(spool_entries).to be_empty
      expect(lock_owner("tf2")).to be_nil
    end
  end
end
