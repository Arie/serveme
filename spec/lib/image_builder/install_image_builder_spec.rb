# typed: false
# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "tmpdir"
require "fileutils"

describe "script/install_image_builder" do
  repository = File.expand_path("../../..", __dir__)

  define_method(:installer) do |*args, env: {}|
    Open3.capture3({ "RUBYOPT" => nil }.merge(env), RbConfig.ruby, "--disable-gems", "#{repository}/script/install_image_builder", *args)
  end

  define_method(:remote_script) do |phase|
    stdout, stderr, status = installer(phase, "arie@host", "--print")
    raise stderr unless status.success?

    stdout
  end

  define_method(:source) { |name| File.read("#{repository}/config/image_builder/#{name}") }

  define_method(:installed_files) do
    remote_script("install").scan(/^echo '([^']+)' \| base64 -d > (\S+)\.new$/).to_h do |encoded, path|
      [ path, encoded.unpack1("m0") ]
    end
  end

  %w[install status uninstall].each do |phase|
    it "prints valid bash for #{phase} that bash must read completely before running" do
      script = remote_script(phase)
      expect(Open3.capture3("bash", "-n", stdin_data: script).last).to be_success

      truncated = script.lines[0...-1].join
      expect(Open3.capture3("bash", "-n", stdin_data: truncated).last).not_to be_success
    end
  end

  [
    [],
    [ "install" ],
    [ "remove", "arie@host" ],
    [ "install", "-oProxyCommand=id" ],
    [ "install", "arie@host", "tf2" ],
    [ "install", "arie@host", "--force" ]
  ].each do |args|
    it "refuses #{args.inspect}" do
      stdout, stderr, status = installer(*args, "--print")

      expect(status).not_to be_success
      expect(stdout).to eq("")
      expect(stderr).to include("usage:")
    end
  end

  it "pipes the script to root on the host over ssh and returns its exit status" do
    Dir.mktmpdir do |dir|
      File.write("#{dir}/ssh", "#!/bin/sh\nprintf '%s\\n' \"$@\" > #{dir}/argv\ncat > #{dir}/stdin\nexit 3\n")
      File.chmod(0o755, "#{dir}/ssh")

      _, _, status = installer("status", "arie@host", env: { "PATH" => "#{dir}:#{ENV.fetch('PATH')}" })

      expect(status.exitstatus).to eq(3)
      expect(File.read("#{dir}/argv").split("\n")).to eq([ "arie@host", "sudo -n bash -s" ])
      expect(File.read("#{dir}/stdin")).to eq(remote_script("status"))
    end
  end

  it "installs the builder and both units from the repository" do
    expect(installed_files).to eq(
      "/usr/local/sbin/serveme-builder" => source("serveme-builder"),
      "/etc/systemd/system/serveme-builder.service" => source("serveme-builder.service"),
      "/etc/systemd/system/serveme-builder.path" => source("serveme-builder.path")
    )
    expect(remote_script("install")).to include("chmod 0755 /usr/local/sbin/serveme-builder.new")
  end

  it "creates the directories with their owners, without recursing into the spool" do
    script = remote_script("install")

    expect(script).to include(
      "install -d -o root -g root -m 0755 /var/lib/serveme-builder\n",
      "install -d -o 52001 -g 52001 -m 0700 /var/lib/serveme-builder/spool\n",
      "install -d -o root -g root -m 0755 /var/lib/serveme-builder/results\n",
      "install -d -o root -g root -m 0700 /etc/serveme-builder/docker\n"
    )
    expect(script).not_to match(/ch(own|mod) -R|config\.json/)
  end

  it "enables the path unit after everything is in place" do
    script = remote_script("install")

    expect(script).to include("systemctl daemon-reload\nsystemctl enable --now serveme-builder.path\n")
    expect(script.index("serveme-builder/spool")).to be < script.index("systemctl enable")
  end

  it "triggers on requests in the spool" do
    expect(source("serveme-builder.path")).to include(
      "\nPathExistsGlob=/var/lib/serveme-builder/spool/*.request\n",
      "\nWantedBy=multi-user.target\n"
    )
  end

  it "runs the builder once, after docker, without a start limit" do
    unit, service = source("serveme-builder.service").split("[Service]")

    expect(unit).to include("\nAfter=docker.service\n", "\nStartLimitIntervalSec=0\n")
    expect(service).to include("\nType=oneshot\n", "\nTimeoutStartSec=3h\n", "\nExecStart=/usr/local/sbin/serveme-builder\n")
  end

  describe "on a host" do
    let(:root) { Dir.mktmpdir }
    let(:credential) { "#{root}/etc/serveme-builder/docker/config.json" }

    before do
      %w[sbin etc/systemd/system etc/serveme-builder/docker var/lib/serveme-builder/spool var/lib/serveme-builder/results stubs].each do |dir|
        FileUtils.mkdir_p("#{root}/#{dir}")
      end
      write_stub "systemctl", "echo \"$*\" >> #{root}/systemctl\n[ \"$1\" != is-enabled ] || echo enabled\n[ \"$1\" != is-active ] || echo active\n"
      write_stub "docker", "[ \"$*\" = 'image inspect ghcr.io/arie/serveme:latest-eu' ]\n"
    end

    after { FileUtils.remove_entry(root) }

    define_method(:write_stub) do |name, body|
      File.write("#{root}/stubs/#{name}", "#!/bin/sh\n#{body}")
      File.chmod(0o755, "#{root}/stubs/#{name}")
    end

    define_method(:run) do |phase|
      script = remote_script(phase)
        .gsub(%r{/etc/(systemd|serveme-builder)|/var/lib/serveme-builder}) { "#{root}#{Regexp.last_match(0)}" }
        .gsub("/usr/local/sbin", "#{root}/sbin")
      env = { "PATH" => "#{root}/stubs:#{HostHelperRunner::PATH}" }
      stdout, stderr, status = Open3.capture3(env, HostHelperRunner::BASH, "-s", stdin_data: script, unsetenv_others: true)
      [ status.exitstatus, stdout + stderr ]
    end

    it "reports the units, directories, credential and app image without showing the credential" do
      File.write(credential, "hunter2")
      File.write("#{root}/var/lib/serveme-builder/spool/tf2-1.request", "")

      _, output = run("status")

      expect(output).to include(
        "serveme-builder.path: enabled, active",
        "#{root}/var/lib/serveme-builder/spool",
        "credential: present",
        "ghcr.io/arie/serveme:latest-eu: present"
      )
      expect(output).not_to include("hunter2", "tf2-1")
    end

    it "fails and warns when things are missing" do
      write_stub "docker", "exit 1\n"

      status, output = run("status")

      expect(status).to eq(1), output
      expect(output).to include(
        "WARNING: #{root}/sbin/serveme-builder is not installed",
        "WARNING: #{credential} is missing",
        "WARNING: ghcr.io/arie/serveme:latest-eu is not present"
      )
    end

    it "uninstalls the units and script, keeps results and credential, and can run twice" do
      kept = [ credential, "#{root}/var/lib/serveme-builder/results/log" ]
      removed = [ "#{root}/sbin/serveme-builder", "#{root}/etc/systemd/system/serveme-builder.service", "#{root}/etc/systemd/system/serveme-builder.path" ]
      (kept + removed).each { |path| File.write(path, "x") }

      2.times do
        status, output = run("uninstall")
        expect(status).to eq(0), output
      end

      expect(removed.select { |path| File.exist?(path) }).to eq([])
      expect(kept.reject { |path| File.exist?(path) }).to eq([])
      expect(File.readlines("#{root}/systemctl", chomp: true)).to eq(
        [ "disable --now serveme-builder.path", "daemon-reload", "daemon-reload" ]
      )
    end
  end
end
