# typed: false
# frozen_string_literal: true

require "spec_helper"

describe "serveme-container" do
  define_method(:run) do |*args, **options|
    HostHelperRunner.run("serveme-container", *args, **options)
  end

  define_method(:expect_refusal) do |*args, **options|
    calls, stderr, status = run(*args, **options)
    expect([ args, options, status, calls ]).to eq([ args, options, 2, [] ])
    expect(stderr).to match(/\Aserveme-container: [^\n]+\n\z/)
    stderr
  end

  let(:image) { "serveme/tf2-cloud-server:latest" }

  it "is executable" do
    expect(File.executable?(Rails.root.join("config/host_helpers/serveme-container"))).to be(true)
  end

  describe "start" do
    let(:fixed_flags) do
      "docker run -d --net=host --cap-drop=ALL --security-opt no-new-privileges " \
      "--cgroup-parent=tf2.slice --security-opt seccomp=/etc/docker/seccomp-tf2.json " \
      "--user 52000:52000 --name res-1-cloud-2"
    end

    it "runs the container with fixed flags and the env from stdin" do
      calls, _, status = run("start", "res-1-cloud-2", stdin: "PORT=27015\nRCON_PASSWORD=a b$(id)\"'\n")
      expect(status).to eq(0)
      expect(calls).to eq([
        "docker run -d --net=host --cap-drop=ALL --security-opt no-new-privileges " \
        "--cgroup-parent=tf2.slice --security-opt seccomp=/etc/docker/seccomp-tf2.json " \
        "--user 52000:52000 --name res-1-cloud-2 -e PORT=27015 -e RCON_PASSWORD=a b$(id)\"' " \
        "serveme/tf2-cloud-server:latest"
      ])
    end

    it "accepts every key the app sends" do
      env = [
        "CALLBACK_URL=https://serveme.tf/api/cloud_servers/2/ready",
        "CALLBACK_TOKEN=token",
        "SSH_AUTHORIZED_KEYS=ssh-ed25519 AAAA==",
        "RCON_PASSWORD=",
        "PORT=27015",
        "TV_PORT=27020",
        "SSH_PORT=22000",
        "CLIENT_PORT=40001",
        "STEAM_PORT=30001",
        "ENABLE_FAKEIP=1",
        "EXPECTED_TF2_VERSION=1234",
        "ENABLE_PLUGINS=0",
        "ENABLE_DEMOS_TF=1",
        "DISCORD_STAC_WEBHOOK_URL=https://example.com/a?b=c"
      ]
      calls, _, status = run("start", "res-1-cloud-2", stdin: env.join("\n"))
      expect(status).to eq(0)
      expect(calls).to eq([ [ fixed_flags, *env.map { |pair| "-e #{pair}" }, image ].join(" ") ])
    end

    it "keeps backslashes, surrounding spaces and a last line without newline" do
      calls, _, status = run("start", "res-1-cloud-2", stdin: "RCON_PASSWORD= a\\nb\\ ")
      expect(status).to eq(0)
      expect(calls).to eq([ "#{fixed_flags} -e RCON_PASSWORD= a\\nb\\  #{image}" ])
    end

    it "accepts the edges of every port range" do
      {
        "PORT" => %w[27000 29999], "TV_PORT" => %w[27000 29999], "SSH_PORT" => %w[22000 22299],
        "CLIENT_PORT" => %w[40000 40299], "STEAM_PORT" => %w[30000 30299]
      }.each do |key, ports|
        ports.each do |port|
          _, _, status = run("start", "res-1-cloud-2", stdin: "#{key}=#{port}\n")
          expect([ key, port, status ]).to eq([ key, port, 0 ])
        end
      end
    end

    it "refuses ports outside their range" do
      {
        "PORT" => %w[26999 30000], "TV_PORT" => %w[26999 30000], "SSH_PORT" => %w[21999 22300],
        "CLIENT_PORT" => %w[39999 40300], "STEAM_PORT" => %w[29999 30300]
      }.each do |key, ports|
        [ *ports, "22", "", "0#{ports.first}", "a[$(reboot)]" ].each do |port|
          expect_refusal("start", "res-1-cloud-2", stdin: "#{key}=#{port}\n")
        end
      end
    end

    it "refuses unknown keys and lines without =" do
      [ "LD_PRELOAD=x", "PATH=/tmp", "=x", "PORT =27015", "port=27015", "PORT RCON_PASSWORD=x", "--privileged=true",
        "--privileged", "RCON_PASSWORD", "PORT", "" ].each do |line|
        expect_refusal("start", "res-1-cloud-2", stdin: "#{line}\n")
      end
    end

    it "validates all of stdin before running anything" do
      expect_refusal("start", "res-1-cloud-2", stdin: "PORT=27015\nRCON_PASSWORD=x\nLD_PRELOAD=x\n")
      expect_refusal("start", "res-1-cloud-2", stdin: "PORT=27015\nLD_PRELOAD=x")
    end

    it "does not echo a rejected line" do
      expect(expect_refusal("start", "res-1-cloud-2", stdin: "S3CRET=hunter2\n")).not_to match(/S3CRET|hunter2/)
      expect(expect_refusal("start", "res-1-cloud-2", stdin: "PORT=31337\n")).not_to include("31337")
    end
  end

  it "reports the container status" do
    calls, _, status, stdout = run("status", "res-1-cloud-2", outputs: { /inspect/ => "running\n" })
    expect(status).to eq(0)
    expect(stdout).to eq("running\n")
    expect(calls).to eq([ "docker inspect -f {{.State.Status}} res-1-cloud-2" ])
  end

  it "removes a container" do
    calls, _, status = run("remove", "res-1-cloud-2")
    expect(status).to eq(0)
    expect(calls).to eq([ "docker rm -f res-1-cloud-2" ])
  end

  it "pulls the image with a timeout" do
    calls, _, status = run("pull")
    expect(status).to eq(0)
    expect(calls).to eq([ "timeout 600 docker pull #{image}", "docker pull #{image}" ])
  end

  describe "has-image" do
    it "prints EXISTS and nothing else" do
      calls, _, status, stdout = run("has-image", outputs: { /image inspect/ => "[{\"Id\": \"x\"}]\n" })
      expect(status).to eq(0)
      expect(stdout).to eq("EXISTS\n")
      expect(calls).to eq([ "docker image inspect #{image}" ])
    end

    it "fails without printing EXISTS when the image is missing" do
      _, _, status, stdout = run("has-image", fail_on: /image inspect/)
      expect(status).to eq(1)
      expect(stdout).to eq("")
    end
  end

  it "prunes dangling images" do
    calls, _, status = run("prune")
    expect(status).to eq(0)
    expect(calls).to eq([ "docker image prune -f" ])
  end

  describe "prune-build-host" do
    let(:listing) do
      [
        "docker image prune -f --filter until=168h",
        "docker images serveme/tf2-cloud-server --format {{.Tag}}"
      ]
    end
    let(:tags) { { /docker images / => "v6\nlatest\nv5\nv4\nv3\nv2\nv1\n" } }

    it "removes all but the newest 3 versioned tags" do
      calls, _, status = run("prune-build-host", outputs: tags)
      expect(status).to eq(0)
      expect(calls).to eq(listing + %w[v3 v2 v1].map { |tag| "docker rmi serveme/tf2-cloud-server:#{tag}" })
    end

    it "removes nothing with 3 versioned tags or none" do
      [ "latest\nv3\nv2\nv1\n", "" ].each do |output|
        calls, _, status = run("prune-build-host", outputs: { /docker images / => output })
        expect(status).to eq(0)
        expect(calls).to eq(listing)
      end
    end

    it "tries the remaining tags when one cannot be removed" do
      calls, _, status = run("prune-build-host", outputs: tags, fail_on: /rmi .*:v3/)
      expect(status).to eq(1)
      expect(calls.grep(/rmi/).size).to eq(3)
    end
  end

  it "refuses names that are not reservation containers" do
    [ "serveme-host-caddy", "res-1-cloud-2 --privileged", "res--cloud-2", "res-1-cloud-", "../x", "res-1-cloud-2\n",
      "x\nres-1-cloud-2", "-f", "" ].each do |name|
      %w[start status remove].each { |verb| expect_refusal(verb, name) }
    end
  end

  it "refuses missing or extra arguments" do
    %w[start status remove].each do |verb|
      expect_refusal(verb)
      expect_refusal(verb, "res-1-cloud-2", "res-1-cloud-3")
    end
    %w[pull has-image prune prune-build-host].each do |verb|
      expect_refusal(verb, "x")
      expect_refusal(verb, "")
    end
  end

  it "refuses unknown or missing verbs" do
    expect_refusal
    expect_refusal("run", "res-1-cloud-2")
    expect(expect_refusal("s3cret")).not_to include("s3cret")
  end
end
