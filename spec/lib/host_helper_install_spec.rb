# typed: false
# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "tmpdir"

describe HostHelperInstall do
  let(:script) { described_class.script("tf2") }
  let(:sudoers_line) { "tf2 ALL=(root) NOPASSWD: /usr/local/sbin/serveme-container, /usr/local/sbin/serveme-firewall" }

  it "is valid shell with the exact sudoers line, before the helpers" do
    expect(system("sh", "-n", "-c", script)).to be true
    expect(script).to include(sudoers_line)
    expect(script.index("/etc/sudoers.d/serveme-helpers-tf2")).to be < script.index("/usr/local/sbin/serveme-container.new")
  end

  [ "root", "", "Tf2", "1tf", "tf2 ALL", "tf2\nroot", "a'b", nil ].each do |username|
    it "rejects #{username.inspect}" do
      expect { described_class.script(username) }.to raise_error(ArgumentError)
    end
  end

  it "loads without Rails or Bundler" do
    path = File.expand_path("../../lib/host_helper_install", __dir__)
    output, status = Open3.capture2e({ "PATH" => ENV.fetch("PATH") }, RbConfig.ruby, "-e", "require ARGV[0]; print HostHelperInstall.script('tf2')", path, unsetenv_others: true)

    expect(status.success?).to be(true), output
    expect(output).to eq(script)
  end

  describe "running it" do
    define_method(:install) do |visudo_status: 0, &check|
      Dir.mktmpdir do |dir|
        sudoers_dir = File.join(dir, "sudoers.d")
        sbin = File.join(dir, "sbin")
        stubs = File.join(dir, "stubs")
        [ sudoers_dir, sbin, stubs ].each { |path| Dir.mkdir(path) }
        { "visudo" => visudo_status, "chown" => 0 }.each do |name, status|
          File.write(File.join(stubs, name), "#!/bin/sh\nexit #{status}\n", perm: 0o755)
        end

        sandboxed = script.gsub("/etc/sudoers.d", sudoers_dir).gsub("/usr/local/sbin", sbin)
        success = system({ "PATH" => "#{stubs}:/usr/bin:/bin" }, "sh", "-c", sandboxed, unsetenv_others: true)
        check.call(success, sudoers_dir, sbin)
      end
    end

    it "installs the sudoers entry and both helpers" do
      install do |success, sudoers_dir, sbin|
        expect(success).to be true
        expect(Dir.children(sudoers_dir)).to eq([ "serveme-helpers-tf2" ])
        sudoers = File.join(sudoers_dir, "serveme-helpers-tf2")
        expect(File.read(sudoers)).to eq("#{sudoers_line.gsub('/usr/local/sbin', sbin)}\n")
        expect(File.stat(sudoers).mode & 0o777).to eq(0o440)
        expect(Dir.children(sbin)).to contain_exactly("serveme-container", "serveme-firewall")
        Dir.children(sbin).each do |name|
          expect(File.binread(File.join(sbin, name))).to eq(File.binread(File.expand_path("../../config/host_helpers/#{name}", __dir__)))
          expect(File.stat(File.join(sbin, name)).mode & 0o777).to eq(0o755)
        end
      end
    end

    it "installs no helper when the sudoers entry does not validate" do
      install(visudo_status: 1) do |success, sudoers_dir, sbin|
        expect(success).to be false
        expect(File.exist?(File.join(sudoers_dir, "serveme-helpers-tf2"))).to be false
        expect(Dir.children(sbin)).to be_empty
      end
    end
  end
end
