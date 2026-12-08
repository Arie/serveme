# typed: false
# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "tmpdir"
require "fileutils"

describe "script/install_host_helpers" do
  installer = File.expand_path("../../../script/install_host_helpers", __dir__)
  iptables_grant = "tf2 ALL=(ALL) NOPASSWD: /usr/sbin/iptables"

  define_method(:installer) do |*args, env: {}|
    Open3.capture3(env, RbConfig.ruby, installer, *args)
  end

  define_method(:remote_script) do |phase, *users|
    stdout, stderr, status = installer(phase, "arie@host", *users, "--print")
    raise stderr unless status.success?

    stdout
  end

  describe "arguments" do
    %w[install lock unlock status].each do |phase|
      it "prints valid bash for #{phase} that bash must read completely before running" do
        script = remote_script(phase, "tf2", "serveme")
        expect(Open3.capture3("bash", "-n", stdin_data: script).last).to be_success

        truncated = script.lines[0...-1].join
        expect(Open3.capture3("bash", "-n", stdin_data: truncated).last).not_to be_success
      end
    end

    it "checks for the helpers before it touches a group" do
      script = remote_script("lock", "tf2")
      expect(script.index("/usr/local/sbin/serveme-container")).to be < script.index("gpasswd -d")
      expect(script.index("/usr/local/sbin/serveme-firewall")).to be < script.index("gpasswd -d")
    end

    [ "root", "Tf2", "1tf", "tf2 ALL", "a'b", "tf2\nroot", "" ].each do |user|
      it "rejects the app user #{user.inspect}" do
        stdout, stderr, status = installer("lock", "arie@host", user, "--print")
        expect(status).not_to be_success
        expect(stdout).to eq("")
        expect(stderr).to include("invalid app user")
      end
    end

    [
      [],
      [ "lock" ],
      [ "lock", "arie@host" ],
      [ "remove", "arie@host", "tf2" ],
      [ "lock", "-oProxyCommand=id", "tf2" ],
      [ "lock", "arie@host", "tf2", "--force" ],
      [ "lock", "tf2@host", "tf2" ]
    ].each do |args|
      it "refuses #{args.inspect}" do
        stdout, _, status = installer(*args, "--print")
        expect(status).not_to be_success
        expect(stdout).to eq("")
      end
    end

    it "says in its usage that unlock is not limited to the listed users" do
      _, stderr, = installer("--help")

      expect(stderr).to include("unlock restores every user any lock on that host touched")
    end

    it "pipes the script to root on the host over ssh and returns its exit status" do
      Dir.mktmpdir do |dir|
        File.write("#{dir}/ssh", "#!/bin/sh\nprintf '%s\\n' \"$@\" > #{dir}/argv\ncat > #{dir}/stdin\nexit 3\n")
        File.chmod(0o755, "#{dir}/ssh")

        _, _, status = installer("status", "arie@host", "tf2", env: { "PATH" => "#{dir}:#{ENV.fetch('PATH')}" })

        expect(status.exitstatus).to eq(3)
        expect(File.read("#{dir}/argv").split("\n")).to eq([ "arie@host", "sudo -n bash -s" ])
        expect(File.read("#{dir}/stdin")).to eq(remote_script("status", "tf2"))
      end
    end
  end

  describe "on a host" do
    let(:root) { Dir.mktmpdir }
    let(:backup) { "#{root}/root/serveme-lock-backup" }
    let(:original_files) do
      {
        "etc/sudoers" => "Defaults env_reset\narie ALL=(ALL) NOPASSWD: ALL\n#{iptables_grant}\n",
        "etc/sudoers.d/serveme-iptables" => "#{iptables_grant}\n",
        "etc/sudoers.d/serveme-helpers-tf2" => "tf2 ALL=(root) NOPASSWD: #{root}/sbin/serveme-container, #{root}/sbin/serveme-firewall\n"
      }
    end

    before do
      %w[etc/sudoers.d root sbin users proc stubs].each { |dir| FileUtils.mkdir_p("#{root}/#{dir}") }
      original_files.each { |path, content| File.write("#{root}/#{path}", content) }
      %w[serveme-container serveme-firewall].each do |helper|
        File.write("#{root}/sbin/#{helper}", "")
        File.chmod(0o755, "#{root}/sbin/#{helper}")
      end
      add_user("tf2", "tf2 docker")
      add_user("netdata", "netdata docker")
      add_user("arie", "arie docker")
      write_stubs
    end

    after { FileUtils.remove_entry(root) }

    define_method(:add_process) do |pid, uid, groups, state: "S"|
      FileUtils.mkdir_p("#{root}/proc/#{pid}")
      File.write("#{root}/proc/#{pid}/status", "Name:\tproc#{pid}\nState:\t#{state}\nUid:\t#{uid}\t#{uid}\t#{uid}\t#{uid}\nGid:\t1000\t1000\t1000\t1000\nGroups:\t#{groups} \n")
    end

    define_method(:add_user) { |name, groups| File.write("#{root}/users/#{name}", groups) }
    define_method(:groups_of) { |name| File.read("#{root}/users/#{name}").split }
    define_method(:file) { |path| File.read("#{root}/#{path}") }
    define_method(:files) do
      Dir.glob("etc/**/*", base: root).select { |path| File.file?("#{root}/#{path}") }.to_h { |path| [ path, file(path) ] }
    end

    define_method(:run) do |phase, *users, env: {}|
      users = [ "tf2" ] if users.empty?
      script = remote_script(phase, *users)
        .gsub("/etc/sudoers", "#{root}/etc/sudoers")
        .gsub("/root/serveme-lock-backup", backup)
        .gsub("/usr/local/sbin", "#{root}/sbin")
        .gsub("/proc/", "#{root}/proc/")
      env = { "PATH" => "#{root}/stubs:/usr/bin:/bin", "SUDO_USER" => "arie" }.merge(env)
      stdout, stderr, status = Open3.capture3(env, "/bin/bash", "-s", stdin_data: script, unsetenv_others: true)
      [ status.exitstatus, stdout + stderr ]
    end

    define_method(:write_stub) do |name, body|
      File.write("#{root}/stubs/#{name}", "#!#{RbConfig.ruby} --disable-gems\nroot = #{root.inspect}\n#{body}")
      File.chmod(0o755, "#{root}/stubs/#{name}")
    end

    define_method(:write_stubs) do
      write_stub "id", <<~'RUBY'
        flag, user = ARGV
        path = "#{root}/users/#{user}"
        exit 1 unless File.exist?(path)
        groups = File.read(path).split
        puts({ "-u" => "1000", "-nG" => groups.join(" "), "-gn" => groups.first }.fetch(flag))
      RUBY
      write_stub "gpasswd", <<~'RUBY'
        flag, user, group = ARGV
        path = "#{root}/users/#{user}"
        groups = File.read(path).split
        flag == "-d" ? groups.delete(group) : groups |= [ group ]
        File.write(path, groups.join(" "))
      RUBY
      write_stub "getent", 'ARGV == %w[group docker] ? puts("docker:x:4242:") : exit(2)'
      write_stub "visudo", <<~'RUBY'
        paths = ARGV == [ "-c" ] ? Dir["#{root}/etc/sudoers", "#{root}/etc/sudoers.d/*"] : [ ARGV.last ]
        exit 1 if paths.any? { |path| File.read(path).include?("BROKEN") }
      RUBY
      write_stub "sudo", <<~'RUBY'
        args = ARGV - [ "-n", "-l" ]
        args.shift
        user, command = args
        exit 1 if File.exist?("#{root}/sudo-fails-#{user}")
        files = [ "#{root}/etc/sudoers", *Dir["#{root}/etc/sudoers.d/*"].reject { |f| File.basename(f).include?(".") }.sort ]
        lines = files.flat_map { |f| File.read(f).gsub("\\\n", " ").lines(chomp: true) }
        names = [ user, *File.read("#{root}/users/#{user}").split.map { |g| "%#{g}" } ]
        specs = lines.filter_map { |l| l.split("=", 2).last.strip if names.include?(l[/\A\s*([^\s,]+)/, 1]) }
        exit(specs.any? { |s| s.include?(command) } ? 0 : 1) if command
        puts "Matching Defaults entries for #{user} on host:"
        puts "    #{lines.grep(/\ADefaults/).map { |l| l.split(' ', 2).last }.join(', ')}"
        puts
        puts "User #{user} may run the following commands on host:"
        specs.each { |s| puts "    #{s}" }
      RUBY
    end

    define_method(:expect_untouched) do
      expect(files).to eq(original_files)
      expect(groups_of("tf2")).to include("docker")
      expect(groups_of("netdata")).to include("docker")
      expect(Dir.exist?(backup)).to be false
    end

    it "removes every copy of the grant and the docker group, keeping a backup" do
      status, output = run("lock")

      expect(status).to eq(0), output
      expect(file("etc/sudoers")).to eq("Defaults env_reset\narie ALL=(ALL) NOPASSWD: ALL\n")
      expect(file("etc/sudoers.d/serveme-iptables")).to eq("")
      expect(groups_of("tf2")).to eq([ "tf2" ])
      expect(groups_of("netdata")).to eq([ "netdata" ])
      expect(groups_of("arie")).to include("docker")
      expect(File.read("#{backup}/original#{root}/etc/sudoers")).to eq(original_files["etc/sudoers"])
      expect(Dir.glob("#{root}/etc/**/*.serveme-new")).to be_empty
    end

    it "can lock twice and unlock back to the original, twice" do
      expect(run("lock").first).to eq(0)
      locked = files
      status, output = run("lock")
      expect(status).to eq(0), output
      expect(files).to eq(locked)

      status, output = run("unlock")
      expect(status).to eq(0), output
      expect(files).to eq(original_files)
      expect(groups_of("tf2")).to include("docker")
      expect(groups_of("netdata")).to include("docker")
      expect(run("unlock").first).to eq(0)
      expect(files).to eq(original_files)
    end

    it "takes a fresh backup after an unlock" do
      run("lock")
      run("unlock")
      File.write("#{root}/etc/sudoers", "#{original_files['etc/sudoers']}# later\n")
      run("lock")
      run("unlock")

      expect(file("etc/sudoers")).to end_with("# later\n")
    end

    it "keeps edits made while locked, and brings back a deleted file" do
      run("lock")
      File.write("#{root}/etc/sudoers", "bob ALL=(ALL) ALL\n", mode: "a")
      File.delete("#{root}/etc/sudoers.d/serveme-iptables")

      status, output = run("unlock")

      expect(status).to eq(0), output
      expect(file("etc/sudoers")).to include("bob ALL=(ALL) ALL").and include(iptables_grant)
      expect(file("etc/sudoers.d/serveme-iptables")).to eq("#{iptables_grant}\n")
    end

    it "keeps edits made between two locks" do
      run("lock")
      File.write("#{root}/etc/sudoers", "bob ALL=(ALL) ALL\n#{iptables_grant}\n", mode: "a")
      run("lock")
      run("unlock")

      expect(file("etc/sudoers")).to include("bob ALL=(ALL) ALL").and include(iptables_grant)
    end

    [
      "tf2 ALL=(root) NOPASSWD: /usr/sbin/iptables, /usr/bin/something",
      "tf2 ALL=(root) NOPASSWD: /usr/bin/something, /usr/sbin/iptables",
      "tf2 ALL=(root) NOPASSWD: /usr/sbin/iptables : ALL=(root) NOPASSWD: ALL",
      "tf2 ALL=(root) NOPASSWD: /usr/sbin/iptables, \\\n    /usr/bin/something"
    ].each do |line|
      it "changes nothing and names the file for #{line.inspect}" do
        original_files["etc/sudoers.d/zz-mixed"] = "#{line}\n"
        File.write("#{root}/etc/sudoers.d/zz-mixed", "#{line}\n")

        status, output = run("lock")

        expect(status).not_to eq(0)
        expect(output).to include("#{root}/etc/sudoers.d/zz-mixed")
        expect_untouched
      end
    end

    it "removes a grant that lists several iptables commands" do
      File.write("#{root}/etc/sudoers.d/two", "tf2 ALL=(root) NOPASSWD: /usr/sbin/iptables, /sbin/iptables -t raw *\n")

      status, output = run("lock")

      expect(status).to eq(0), output
      expect(file("etc/sudoers.d/two")).to eq("")
    end

    {
      "through a group" => "%tf2 ALL=(root) NOPASSWD: /usr/sbin/iptables",
      "without NOPASSWD" => "tf2 ALL=(root) /usr/sbin/iptables",
      "of everything" => "tf2 ALL=(ALL:ALL) ALL",
      "to docker" => "tf2 ALL=(root) NOPASSWD: /usr/bin/docker",
      "to ip6tables" => "tf2 ALL=(root) NOPASSWD: /usr/sbin/ip6tables",
      "to any other command" => "tf2 ALL=(root) NOPASSWD: /usr/bin/something"
    }.each do |description, line|
      it "rolls everything back when root access #{description} would remain" do
        original_files["etc/sudoers.d/other"] = "#{line}\n"
        File.write("#{root}/etc/sudoers.d/other", "#{line}\n")

        status, output = run("lock")

        expect(status).not_to eq(0)
        expect(output).to include("still", line.split.last, "by hand")
        expect(output).not_to include("Locked")
        expect_untouched
      end
    end

    it "names every command that has to be removed by hand" do
      File.write("#{root}/etc/sudoers.d/other", "tf2 ALL=(root) NOPASSWD: /usr/bin/docker, /bin/sh\n")

      status, output = run("lock")

      expect(status).not_to eq(0)
      expect(output).to include("/usr/bin/docker, /bin/sh")
    end

    it "says it is locked when no process holds the docker group" do
      status, output = run("lock")

      expect(status).to eq(0), output
      expect(output).to include("Locked.")
      expect(output).not_to include("not yet effective")
    end

    it "does not claim to be locked while processes still hold the docker group" do
      add_process(11, 1000, "4242")

      status, output = run("lock")

      expect(status).to eq(0), output
      expect(output).to match(/not yet effective for:\n(.*\n)*tf2: 11 proc11\n(.*\n)*netdata: 11 proc11\n/)
      expect(output).not_to include("Locked.")
      expect(groups_of("tf2")).to eq([ "tf2" ])
    end

    it "ignores zombies, which can no longer use the group" do
      add_process(11, 1000, "4242", state: "Z")

      _, output = run("lock")

      expect(output).to include("Locked.")
    end

    it "reports the other users when sudo cannot list one" do
      add_user("other", "other")
      File.write("#{root}/sudo-fails-tf2", "")

      status, output = run("status", "tf2", "other")

      expect(status).to eq(0), output
      expect(output).to match(/WARNING.*tf2/)
      expect(output).to include("User other may run")
    end

    %w[install lock].each do |phase|
      it "refuses to #{phase} when one of the users does not exist" do
        status, output = run(phase, "tf2", "ghost")

        expect(status).not_to eq(0)
        expect(output).to include("ghost")
        expect_untouched
      end
    end

    it "refuses to lock the login the operator came in with" do
      status, = run("lock", env: { "SUDO_USER" => "tf2" })

      expect(status).not_to eq(0)
      expect_untouched
    end

    it "refuses to lock when a helper is missing" do
      File.delete("#{root}/sbin/serveme-firewall")

      expect(run("lock").first).not_to eq(0)
      expect_untouched
    end

    it "refuses to lock when the helper grant is missing" do
      original_files.delete("etc/sudoers.d/serveme-helpers-tf2")
      File.delete("#{root}/etc/sudoers.d/serveme-helpers-tf2")

      expect(run("lock").first).not_to eq(0)
      expect_untouched
    end

    it "refuses to lock when sudoers is already invalid" do
      original_files["etc/sudoers.d/bad"] = "BROKEN\n"
      File.write("#{root}/etc/sudoers.d/bad", "BROKEN\n")

      expect(run("lock").first).not_to eq(0)
      expect_untouched
    end

    it "refuses to lock when docker is a primary group" do
      add_user("tf2", "docker")

      expect(run("lock").first).not_to eq(0)
      expect(files).to eq(original_files)
      expect(groups_of("netdata")).to include("docker")
    end

    it "reports groups, grants, kept environment and processes still in the docker group" do
      File.write("#{root}/etc/sudoers", "Defaults env_keep += LD_PRELOAD, !env_reset\n", mode: "a")
      add_process(11, 1000, "4242")
      add_process(12, 1000, "50")
      add_process(13, 1, "4242")

      status, output = run("status")

      expect(status).to eq(0), output
      expect(output).to include("tf2 docker").and include("/usr/sbin/iptables")
      expect(output).to match(/WARNING.*env_keep/).and match(/WARNING.*!env_reset/)
      expect(output).to include("11 proc11")
      expect(output).not_to include("proc12")
      expect(output).not_to include("proc13")
      expect(files.keys).to match_array(original_files.keys)
    end
  end
end
