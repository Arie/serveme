# typed: false
# frozen_string_literal: true

require "spec_helper"

describe "serveme-builder" do
  let(:script) { "config/image_builder/serveme-builder" }
  let(:base) { Dir.mktmpdir }
  let(:spool) { File.join(base, "spool") }
  let(:results) { File.join(base, "results") }
  let(:app_image) { "ghcr.io/arie/serveme:latest-eu" }
  let(:digest) { "sha256:#{"ab" * 32}" }
  let(:outputs) do
    {
      /\Adocker create / => "context-container\n",
      /\Adocker inspect / => "serveme/tf2-cloud-server@#{digest}\n"
    }
  end

  before do
    Dir.mkdir(spool)
    Dir.mkdir(results)
  end

  after { FileUtils.remove_entry(base) }

  define_method(:request) do |name, body = "", age: 0|
    path = File.join(spool, name)
    File.write(path, body)
    File.utime(Time.now - age, Time.now - age, path)
    path
  end

  define_method(:run_builder) do |**options|
    calls, stderr, status, stdout = HostHelperRunner.run(script, base: base, outputs: outputs, **options)
    expect([ status, stdout ]).to eq([ 0, "" ])
    [ calls.grep(/\Adocker /), stderr, calls ]
  end

  define_method(:result) do |name, file = "status"|
    path = File.join(results, name, file)
    File.read(path) if File.exist?(path)
  end

  define_method(:context_dir) do |calls|
    calls.grep(/\Adocker cp /).first.split.last
  end

  define_method(:expect_empty_spool) do
    expect(Dir.children(spool)).to eq([])
  end

  it "is executable" do
    expect(File.executable?(Rails.root.join(script))).to be(true)
  end

  it "uses the legacy builder and its own docker config" do
    source = File.read(Rails.root.join(script))
    expect(source).to include("\nexport DOCKER_BUILDKIT=0\n", "\nexport DOCKER_CONFIG=/etc/serveme-builder/docker\n")
  end

  it "does nothing without requests" do
    calls, stderr = run_builder
    expect([ calls, stderr ]).to eq([ [], "" ])
  end

  describe "tf2" do
    it "builds and pushes from the app image" do
      request("tf2-42.request", "version=12345678\nno_cache=0\nforce_pull=0\n")
      calls, = run_builder
      context = context_dir(calls)
      dir = "#{context}/tf2-cloud-server"

      expect(calls.map { |line| line.sub(/CACHEBUST=\d{19} /, "CACHEBUST=now ") }).to eq([
        "docker create --pull never #{app_image}",
        "docker cp context-container:/rails/docker/. #{context}",
        "docker rm context-container",
        "docker build --target tf2-base --build-arg TF2_VERSION=12345678 -t serveme/tf2-base:latest #{dir}",
        "docker build --target tf2-sourcemod --build-arg TF2_VERSION=12345678 -t serveme/tf2-sourcemod:latest #{dir}",
        "docker build --build-arg TF2_VERSION=12345678 --build-arg CACHEBUST=now " \
        "-t serveme/tf2-cloud-server:latest -t serveme/tf2-cloud-server:12345678 #{dir}",
        "docker push serveme/tf2-cloud-server:latest",
        "docker push serveme/tf2-cloud-server:12345678",
        "docker inspect --format={{index .RepoDigests 0}} serveme/tf2-cloud-server:latest"
      ])
      expect(result("tf2-42")).to eq("succeeded")
      expect(result("tf2-42", "digest")).to eq(digest)
      expect(result("tf2-42", "log")).to include("$ docker push serveme/tf2-cloud-server:12345678\n")
      expect(File.exist?(context)).to be(false)
      expect_empty_spool
    end

    it "leaves results readable by the app" do
      request("tf2-42.request", "version=12345678\n")
      run_builder
      modes = [ "", "/log", "/status", "/digest" ].map { |file| File.stat("#{results}/tf2-42#{file}").mode & 0o777 }
      expect(modes).to eq([ 0o755, 0o644, 0o644, 0o644 ])
    end

    it "rebuilds sourcemod and the final image with no_cache" do
      request("tf2-42.request", "version=12345678\nno_cache=1\n")
      calls, = run_builder
      builds = calls.grep(/\Adocker build /)
      expect(builds.map { |line| line.match?(/--build-arg SOURCEMOD_CACHEBUST=\d{19} /) }).to eq([ false, true, true ])
      expect(builds.grep(/--pull/)).to eq([])
    end

    it "busts the cache with its own value, not the request number" do
      values = 2.times.map do
        FileUtils.rm_rf(File.join(results, "tf2-42"))
        request("tf2-42.request", "version=12345678\nno_cache=1\n")
        calls, = run_builder
        calls.grep(/\Adocker build /).last.scan(/CACHEBUST=(\d+)/).flatten
      end

      expect(values.flatten).to all(match(/\A\d{19}\z/))
      expect(values.map { |pair| pair.uniq.size }).to eq([ 1, 1 ])
      expect(values.first).not_to eq(values.last)
    end

    it "pulls base images for all three builds with force_pull" do
      request("tf2-42.request", "version=12345678\nforce_pull=1")
      calls, = run_builder
      builds = calls.grep(/\Adocker build /)
      expect(builds.size).to eq(3)
      expect(builds).to all(start_with("docker build --pull "))
      expect(builds.grep(/SOURCEMOD_CACHEBUST/)).to eq([])
    end

    it "succeeds without a digest when there is none" do
      outputs[/\Adocker inspect /] = "<no value>\n"
      request("tf2-42.request", "version=12345678\n")
      run_builder
      expect(result("tf2-42")).to eq("succeeded")
      expect(result("tf2-42", "digest")).to be_nil
    end
  end

  describe "the last built tf2 version" do
    let(:version_file) { File.join(base, "tf2_version") }

    define_method(:build_version) do |version, **options|
      request("tf2-42.request", "version=#{version}\n")
      run_builder(**options).first
    end

    it "is recorded after a successful build" do
      build_version("12345678")

      expect(File.read(version_file)).to eq("12345678")
      expect(File.stat(version_file).mode & 0o777).to eq(0o644)
    end

    [ "20000000", "20000000\n" ].each do |recorded|
      it "refuses a version older than #{recorded.inspect}" do
        File.write(version_file, recorded)

        calls = build_version("19999999")

        expect(calls).to eq([])
        expect(result("tf2-42")).to eq("failed")
        expect(result("tf2-42", "log")).to eq("version older than last build\n")
        expect(File.read(version_file)).to eq(recorded)
        expect_empty_spool
      end
    end

    %w[20000000 20000001].each do |version|
      it "builds #{version} after 20000000" do
        File.write(version_file, "20000000")

        build_version(version)

        expect(result("tf2-42")).to eq("succeeded")
        expect(File.read(version_file)).to eq(version)
      end
    end

    [ "", "garbage", "999999999", "99999999\n99999999", "a[$(id)]" ].each do |recorded|
      it "does not restrict anything when it holds #{recorded.inspect}" do
        File.write(version_file, recorded)

        build_version("10000000")

        expect(result("tf2-42")).to eq("succeeded")
        expect(File.read(version_file)).to eq("10000000")
      end
    end

    it "is not recorded when the second push fails" do
      File.write(version_file, "10000000")

      build_version("12345678", fail_on: /\Adocker push .*:12345678\z/)

      expect(result("tf2-42")).to eq("failed")
      expect(File.read(version_file)).to eq("10000000")
    end

    it "leaves the other images alone" do
      File.write(version_file, "99999999")
      request("caddy-7.request")

      run_builder

      expect(result("caddy-7")).to eq("succeeded")
      expect(File.read(version_file)).to eq("99999999")
    end
  end

  describe "interruption" do
    define_method(:leftover) do |name, status|
      dir = File.join(results, name)
      Dir.mkdir(dir)
      File.write(File.join(dir, "status"), status)
      File.write(File.join(dir, "log"), "step\n")
    end

    it "fails the builds a killed builder left running" do
      leftover("tf2-1", "running")
      leftover("caddy-2", "running")
      leftover("caddy-3", "succeeded")

      run_builder

      expect([ result("tf2-1"), result("caddy-2"), result("caddy-3") ]).to eq(%w[failed failed succeeded])
      expect(result("tf2-1", "log")).to eq("step\nbuild interrupted\n")
      expect(result("caddy-3", "log")).to eq("step\n")
    end

    %w[TERM INT].each do |signal|
      it "fails the build in progress on #{signal} and stops there" do
        request("tf2-1.request", "version=12345678\n", age: 60)
        request("caddy-2.request")

        calls, _, status = HostHelperRunner.run(script, base: base, outputs: outputs, signal_on: { /--target tf2-base/ => signal })

        expect(status).to eq(143)
        expect(calls.last).to include("--target tf2-base")
        expect(result("tf2-1")).to eq("failed")
        expect(result("tf2-1", "log")).to end_with("build interrupted\n")
        expect(File.exist?(context_dir(calls))).to be(false)
        expect(Dir.children(spool)).to eq([ "caddy-2.request" ])
        expect(Dir.children(results)).to eq([ "tf2-1" ])
        expect(File.exist?(File.join(base, "tf2_version"))).to be(false)
      end
    end
  end

  { "caddy" => "caddy-cloudflare", "websocket-echo" => "websocket-echo" }.each do |image, directory|
    it "builds and pushes #{image}" do
      request("#{image}-7.request", "no_cache=0\nforce_pull=0\n")
      calls, = run_builder
      expect(calls.drop(3)).to eq([
        "docker build --pull -t serveme/#{directory}:latest #{context_dir(calls)}/#{directory}",
        "docker push serveme/#{directory}:latest"
      ])
      expect(result("#{image}-7")).to eq("succeeded")
    end
  end

  it "accepts an empty body for the images without a version" do
    request("caddy-7.request")
    run_builder
    expect(result("caddy-7")).to eq("succeeded")
  end

  describe "failures" do
    it "retries a push that fails twice" do
      request("caddy-7.request")
      calls, _, all_calls = run_builder(fail_on: /\Adocker push /, fail_limit: 2)
      expect(calls.grep(/\Adocker push /).size).to eq(3)
      expect(all_calls.grep("sleep 15").size).to eq(2)
      expect(result("caddy-7")).to eq("succeeded")
    end

    it "gives up after three failed pushes" do
      request("tf2-42.request", "version=12345678\n")
      calls, = run_builder(fail_on: /\Adocker push /)
      expect(calls.grep(/\Adocker push /)).to eq([ "docker push serveme/tf2-cloud-server:latest" ] * 3)
      expect(result("tf2-42")).to eq("failed")
      expect(result("tf2-42", "digest")).to be_nil
    end

    it "stops a failed build and still runs the later requests" do
      request("tf2-1.request", "version=12345678\n", age: 60)
      request("caddy-2.request")
      calls, = run_builder(fail_on: /--target tf2-base/)
      expect(calls.grep(/tf2-sourcemod|push serveme\/tf2/)).to eq([])
      expect(result("tf2-1")).to eq("failed")
      expect(result("tf2-1", "log")).to include("--target tf2-base")
      expect(result("caddy-2")).to eq("succeeded")
    end

    it "removes the context container when the copy fails" do
      request("caddy-7.request")
      calls, = run_builder(fail_on: /\Adocker cp /)
      expect(calls.last).to eq("docker rm context-container")
      expect(calls.grep(/\Adocker build /)).to eq([])
      expect(result("caddy-7")).to eq("failed")
    end
  end

  describe "the queue" do
    it "processes the oldest request first" do
      request("caddy-1.request", age: 10)
      request("websocket-echo-2.request", age: 100)
      request("tf2-3.request", "version=12345678\n", age: 50)
      calls, = run_builder
      expect(calls.grep(/\Adocker push /).map { |line| line[/serveme\/[a-z0-9-]+/] }.uniq)
        .to eq(%w[serveme/websocket-echo serveme/tf2-cloud-server serveme/caddy-cloudflare])
    end

    it "skips a request withdrawn during an earlier build" do
      request("caddy-1.request", age: 10)
      withdrawn = request("websocket-echo-2.request")
      calls, stderr = run_builder(remove_on: { /\Adocker push / => withdrawn })
      expect(calls.grep(/websocket-echo/)).to eq([])
      expect(Dir.children(results)).to eq([ "caddy-1" ])
      expect(stderr).to eq("")
    end

    it "drops a request that already has a result" do
      Dir.mkdir(File.join(results, "caddy-7"))
      request("caddy-7.request")
      calls, = run_builder
      expect(calls).to eq([])
      expect(Dir.children(File.join(results, "caddy-7"))).to eq([])
      expect_empty_spool
    end

    it "leaves the app's unfinished temp files alone" do
      request(".caddy-7.request.tmp")
      request(".caddy-8.request")
      calls, = run_builder
      expect(calls).to eq([])
      expect(Dir.children(spool)).to contain_exactly(".caddy-7.request.tmp", ".caddy-8.request")
    end

    it "deletes results older than 30 days" do
      old = File.join(results, "caddy-1")
      recent = File.join(results, "caddy-2")
      [ old, recent ].each { |dir| Dir.mkdir(dir) }
      File.utime(Time.now - 32 * 86_400, Time.now - 32 * 86_400, old)
      File.utime(Time.now - 29 * 86_400, Time.now - 29 * 86_400, recent)
      run_builder
      expect(Dir.children(results)).to eq([ "caddy-2" ])
    end
  end

  describe "hostile entries" do
    let(:secret) { "TOPSECRET" }

    define_method(:expect_refused) do |name = "caddy-7"|
      calls, stderr = run_builder
      expect(calls).to eq([])
      expect_empty_spool
      expect(result(name)).to eq("failed")
      expect(result(name, "log")).to eq("request refused\n")
      expect(Dir.children(File.join(results, name))).to contain_exactly("log", "status")
      expect(stderr).to eq("")
    end

    it "refuses a symlink and leaves its target alone" do
      target = File.join(base, "shadow")
      File.write(target, "no_cache=1\n")
      File.symlink(target, File.join(spool, "caddy-7.request"))
      expect_refused
      expect(File.read(target)).to eq("no_cache=1\n")
    end

    it "refuses a dangling symlink" do
      File.symlink(File.join(base, secret), File.join(spool, "caddy-7.request"))
      expect_refused
    end

    it "refuses a FIFO without blocking" do
      File.mkfifo(File.join(spool, "caddy-7.request"))
      expect_refused
    end

    it "refuses a directory" do
      Dir.mkdir(File.join(spool, "caddy-7.request"))
      File.write(File.join(spool, "caddy-7.request", "-rf"), secret)
      expect_refused
    end

    {
      "a huge file" => "no_cache=0\n" + ("\n" * 1_000_000),
      "an unknown key" => "TOPSECRET=1\n",
      "a repeated key" => "no_cache=0\nno_cache=1\n",
      "a blank line" => "no_cache=0\n\n",
      "a NUL byte" => "no_cache=0\0\n",
      "a carriage return" => "no_cache=0\r\n",
      "a bad flag" => "force_pull=2\n",
      "shell text" => "no_cache=$(echo TOPSECRET)\n",
      "a version for caddy" => "version=12345678\n"
    }.each do |description, body|
      it "refuses #{description}" do
        request("caddy-7.request", body)
        expect_refused
      end
    end

    {
      "a missing version" => "no_cache=0\n",
      "a short version" => "version=1234567\n",
      "a long version" => "version=123456789\n",
      "shell text as version" => "version=$(echo TOPSECRET)\n",
      "a repeated version" => "version=12345678\nversion=12345678\n",
      "text after the version" => "version=12345678 --push\n"
    }.each do |description, body|
      it "refuses tf2 with #{description}" do
        request("tf2-7.request", body)
        expect_refused("tf2-7")
      end
    end

    [
      "TOPSECRET.request",
      "caddy.request",
      "caddy-.request",
      "caddy-1x.request",
      "-rf.request",
      "--help.request",
      "*.request",
      "a b.request",
      "caddy-1\n.request",
      "x\ncaddy-1.request",
      "caddy-1 caddy-2.request",
      "$(echo TOPSECRET).request",
      "xcaddy-1.request"
    ].each do |name|
      it "removes #{name.inspect} without a result" do
        request(name, secret)
        request("caddy-9.request", age: -60)
        calls, stderr = run_builder
        expect(calls.grep(/\Adocker push /)).to eq([ "docker push serveme/caddy-cloudflare:latest" ])
        expect(Dir.children(results)).to eq([ "caddy-9" ])
        expect(stderr).to eq("serveme-builder: removed a request with an invalid name\n")
        expect_empty_spool
      end
    end
  end
end
