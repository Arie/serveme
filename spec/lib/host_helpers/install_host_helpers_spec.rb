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
    Open3.capture3({ "RUBYOPT" => nil }.merge(env), RbConfig.ruby, "--disable-gems", installer, *args)
  end

  remote_scripts = {}

  define_method(:remote_script) do |phase, *users|
    remote_scripts[[ phase, *users ]] ||= begin
      stdout, stderr, status = installer(phase, "arie@host", *users, "--print")
      raise stderr unless status.success?

      stdout
    end
  end

  describe "arguments" do
    %w[install lock unlock uninstall status gate ungate].each do |phase|
      it "prints valid bash for #{phase} that bash must read completely before running" do
        script = remote_script(phase, "tf2", "serveme")
        expect(Open3.capture3("bash", "-n", stdin_data: script).last).to be_success

        truncated = script.lines[0...-1].join
        expect(Open3.capture3("bash", "-n", stdin_data: truncated).last).not_to be_success
      end
    end

    it "gates and ungates only the app's own keys" do
      Dir.mktmpdir do |dir|
        keys = File.join(dir, ".ssh", "authorized_keys")
        FileUtils.mkdir_p(File.dirname(keys))
        lines = [
          "ssh-rsa AAAA1 arie@laptop",
          'from="1.2.3.4" ssh-rsa AAAA2 serveme-app-eu-rsa4096-2026',
          "ssh-rsa AAAA3 serveme-cloud-eu-rsa4096-2026"
        ]
        stubs = <<~SH
          getent() { echo "tf2:x:1000:1000::#{dir}:/bin/bash"; }
          id() { echo 1000; }
          chown() { :; }
        SH
        run = lambda do |phase|
          script = remote_script(phase, "tf2").sub("/usr/local/sbin/serveme-ssh-gate.new", "#{dir}/gate.new").gsub("mv -f /usr/local/sbin/serveme-ssh-gate.new /usr/local/sbin/serveme-ssh-gate", "true").gsub("/usr/local/sbin/serveme-ssh-gate.new", "#{dir}/gate.new")
          out, err, status = Open3.capture3({ "PATH" => "#{HostHelperRunner::GNUBIN}#{ENV.fetch("PATH")}" }, HostHelperRunner::BASH, stdin_data: script.sub("set -euo pipefail\n", "set -euo pipefail\n#{stubs}"))
          raise err unless status.success?

          out
        end

        File.write(keys, lines.join("\n") + "\n")
        expect(run.call("gate")).to include("tf2: 2 of 2 app keys gated")
        gate = 'restrict,command="/usr/local/sbin/serveme-ssh-gate"'
        expect(File.read(keys).lines.map(&:chomp)).to eq([ lines[0], "#{gate},#{lines[1]}", "#{gate} #{lines[2]}" ])
        expect(run.call("gate")).to include("tf2: 2 of 2 app keys gated")
        expect(run.call("ungate")).to include("tf2: 0 of 2 app keys gated")
        expect(File.read(keys).lines.map(&:chomp)).to eq(lines)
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

    it "says in its usage that hosts get a new helper verb before the app does" do
      _, stderr, = installer("--help")

      expect(stderr).to include("new helper verb", "before deploying")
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
      write_helper "serveme-container", "#!/bin/sh\n[ \"$*\" = has-image ] && echo EXISTS\n"
      write_helper "serveme-firewall", File.read(File.expand_path("../../../config/host_helpers/serveme-firewall", __dir__))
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

    define_method(:write_helper) do |name, body|
      File.write("#{root}/sbin/#{name}", body)
      File.chmod(0o755, "#{root}/sbin/#{name}")
    end

    define_method(:add_file) do |path, content|
      FileUtils.mkdir_p(File.dirname("#{root}/#{path}"))
      File.write("#{root}/#{path}", content)
      original_files[path] = content if path.start_with?("etc/")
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
        .gsub(%r{/etc/(sudoers|systemd|cron|logrotate\.d)}) { "#{root}#{Regexp.last_match(0)}" }
        .gsub("/var/lib/systemd/linger", "#{root}/linger")
        .gsub("/root/serveme-lock-backup", backup)
        .gsub("/usr/local/sbin", "#{root}/sbin")
        .gsub("/proc/", "#{root}/proc/")
      env = { "PATH" => "#{root}/stubs:#{HostHelperRunner::PATH}", "SUDO_USER" => "arie" }.merge(env)
      stdout, stderr, status = Open3.capture3(env, HostHelperRunner::BASH, "-s", stdin_data: script, unsetenv_others: true)
      [ status.exitstatus, stdout + stderr ]
    end

    define_method(:write_stub) do |name, body, ruby: false|
      header = ruby ? "#!#{RbConfig.ruby} --disable-gems\nroot = #{root.inspect}" : "#!/bin/sh\nroot='#{root}'"
      File.write("#{root}/stubs/#{name}", "#{header}\n#{body}")
      File.chmod(0o755, "#{root}/stubs/#{name}")
    end

    define_method(:write_stubs) do
      write_stub "id", <<~'SH'
        [ -f "$root/users/$2" ] || exit 1
        read -r first rest < "$root/users/$2"
        case $1 in
          -u) echo 1000 ;;
          -nG) echo "$first${rest:+ $rest}" ;;
          -gn) echo "$first" ;;
          *) exit 1 ;;
        esac
      SH
      write_stub "gpasswd", <<~'SH'
        read -r groups < "$root/users/$2"
        new=
        for group in $groups; do
          [ "$1" = -d ] && [ "$group" = "$3" ] && continue
          new="$new $group"
        done
        case " $groups " in *" $3 "*) ;; *) [ "$1" = -d ] || new="$new $3" ;; esac
        printf '%s' "${new# }" > "$root/users/$2"
      SH
      write_stub "getent", '[ "$*" = "group docker" ] || exit 2; echo docker:x:4242:'
      write_stub "visudo", <<~'SH'
        if [ "$*" = -c ]; then
          set -- "$root/etc/sudoers" "$root"/etc/sudoers.d/*
        else
          for last; do :; done
          set -- "$last"
        fi
        for path; do
          [ -e "$path" ] || exit 1
          grep -q BROKEN "$path" && exit 1
        done
        exit 0
      SH
      write_stub "loginctl", <<~'SH'
        [ -f "$root/logind-$2" ] || { echo "Failed to get user: User ID is not logged in or lingering" >&2; exit 1; }
        cat "$root/logind-$2"
        echo
      SH
      write_stub "sudo", <<~'RUBY', ruby: true
        if ARGV.first == "-u"
          _, user, _, _, command, *rest = ARGV
          files = Dir["#{root}/etc/sudoers.d/*"]
          abort "sudo: a password is required" unless files.any? { |f| File.read(f).match?(/^#{user} .*#{command}/) }
          abort "sudo: #{command}: command not found" unless File.executable?(command)
          exec command, *rest
        end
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
      add_file("etc/sudoers.d/serveme-helpers-other", "other ALL=(root) NOPASSWD: #{root}/sbin/serveme-container, #{root}/sbin/serveme-firewall\n")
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

    describe "uninstall" do
      let(:helpers) { %w[serveme-container serveme-firewall] }

      define_method(:installed) { Dir.children("#{root}/sbin").sort }

      it "removes the helpers and the grant, and can run twice" do
        status, output = run("uninstall")

        expect(status).to eq(0), output
        expect(installed).to be_empty
        expect(files).to eq(original_files.except("etc/sudoers.d/serveme-helpers-tf2"))
        expect(groups_of("tf2")).to include("docker")

        status, output = run("uninstall")
        expect(status).to eq(0), output
      end

      it "refuses while the host is locked, and works after unlock" do
        run("lock")
        locked = files

        status, output = run("uninstall")

        expect(status).not_to eq(0)
        expect(output).to include("unlock")
        expect(files).to eq(locked)
        expect(installed).to eq(helpers)

        run("unlock")
        status, output = run("uninstall")
        expect(status).to eq(0), output
        expect(installed).to be_empty
      end

      it "refuses when a user would have no access at all" do
        add_user("new", "new")
        add_file("etc/sudoers.d/serveme-helpers-new", "new ALL=(root) NOPASSWD: #{root}/sbin/serveme-container\n")

        status, output = run("uninstall", "tf2", "new")

        expect(status).not_to eq(0)
        expect(output).to include("new", "no access")
        expect(files).to eq(original_files)
        expect(installed).to eq(helpers)
      end

      {
        "an iptables grant that asks for a password" => "new ALL=(root) /usr/sbin/iptables",
        "only ip6tables" => "new ALL=(root) NOPASSWD: /usr/sbin/ip6tables"
      }.each do |description, line|
        it "does not count #{description} as access" do
          add_user("new", "new")
          add_file("etc/sudoers.d/new", "#{line}\n")

          expect(run("uninstall", "new").first).not_to eq(0)
          expect(installed).to eq(helpers)
        end
      end

      it "accepts an iptables grant in place of the docker group" do
        add_user("tf2", "tf2")

        status, output = run("uninstall")

        expect(status).to eq(0), output
        expect(installed).to be_empty
      end

      it "changes nothing while an account that was not listed has a helper grant" do
        add_file("etc/sudoers.d/serveme-helpers-other", "other ALL=(root) NOPASSWD: #{root}/sbin/serveme-container\n")

        status, output = run("uninstall")

        expect(status).not_to eq(0)
        expect(output).to include("other", "kept")
        expect(files).to eq(original_files)
        expect(installed).to eq(helpers)
      end
    end

    describe "preflight" do
      it "passes when both helpers answer" do
        status, output = run("status")

        expect(status).to eq(0), output
        expect(output).to include("preflight tf2: OK")
      end

      {
        "serveme-container" => "#!/bin/sh\necho 'permission denied on the docker socket' >&2\nexit 1\n",
        "serveme-firewall" => "#!/bin/sh\necho 'serveme-firewall: unknown verb' >&2\nexit 1\n"
      }.each do |helper, body|
        it "fails on a wrong answer from #{helper}, shows it and finishes the report" do
          write_helper(helper, body)
          add_process(11, 1000, "4242")

          status, output = run("status")

          expect(status).to eq(1), output
          expect(output).to include("preflight tf2: FAILED", body[/echo '([^']+)'/, 1])
          expect(output).not_to include("preflight tf2: OK")
          expect(output).to include("User tf2 may run", "11 proc11")
        end
      end

      it "fails for a user without the grant and still checks the next one" do
        add_user("new", "new")

        status, output = run("status", "new", "tf2")

        expect(status).to eq(1), output
        expect(output).to include("preflight new: FAILED", "a password is required", "preflight tf2: OK")
      end

      it "fails when the helpers are not installed" do
        run("uninstall")

        status, output = run("status")

        expect(status).to eq(1), output
        expect(output).to include("not installed", "preflight tf2: FAILED")
      end
    end

    describe "status warnings" do
      %w[disk lxd incus-admin libvirt sudo wheel shadow].each do |group|
        it "warns about the #{group} group" do
          add_user("tf2", "tf2 #{group}")

          _, output = run("status")

          expect(output).to include("WARNING: tf2 is in the #{group} group")
        end
      end

      it "names the system files that mention the home directory" do
        mentioning = %w[etc/systemd/system/a.service etc/crontab etc/cron.d/b etc/cron.daily/c etc/logrotate.d/d]
        mentioning.each { |path| add_file(path, "run /home/tf2/x\n") }
        add_file("etc/cron.d/neighbour", "run /home/tf2server/x\n")

        status, output = run("status")

        expect(status).to eq(0), output
        expect(output).to include("WARNING", *mentioning.map { |path| "#{root}/#{path}" })
        expect(output).not_to include("neighbour")
      end

      it "warns about linger reported by loginctl" do
        File.write("#{root}/logind-tf2", "Linger=yes")

        _, output = run("status")

        expect(output).to match(/WARNING.*tf2.*linger/)
      end

      it "warns about a linger file when loginctl knows nothing" do
        add_file("linger/tf2", "")

        _, output = run("status")

        expect(output).to match(/WARNING.*tf2.*linger/)
      end

      it "has nothing to warn about on a plain user" do
        File.write("#{root}/logind-tf2", "Linger=no")

        status, output = run("status")

        expect(status).to eq(0), output
        expect(output).not_to include("WARNING")
      end

      it "does without loginctl" do
        write_stub "loginctl", "exit 127"

        status, output = run("status")

        expect(status).to eq(0), output
        expect(output).not_to include("linger")
      end
    end

    {
      "a SETENV tag" => "tf2 ALL=(root) NOPASSWD: SETENV: __HELPER__",
      "a setenv default" => "Defaults env_reset, setenv",
      "a setenv default for the user" => "Defaults:tf2 setenv"
    }.each do |description, line|
      it "warns about #{description} and rolls the lock back" do
        add_file("etc/sudoers.d/zz-setenv", "#{line.sub('__HELPER__', "#{root}/sbin/serveme-firewall")}\n")

        _, output = run("status")
        expect(output).to match(/WARNING.*tf2.*setenv/i)

        status, output = run("lock")
        expect(status).not_to eq(0)
        expect(output).to match(/setenv/i)
        expect_untouched
      end
    end

    it "does not mistake env_reset, !setenv or NOSETENV for setenv" do
      add_file("etc/sudoers.d/zz-setenv", "Defaults env_reset, !setenv\ntf2 ALL=(root) NOPASSWD: NOSETENV: #{root}/sbin/serveme-firewall\n")

      _, output = run("status")
      expect(output).not_to match(/WARNING/)

      status, output = run("lock")
      expect(status).to eq(0), output
    end

    it "says how to restart a lingering user manager when the lock is not effective yet" do
      add_process(11, 1000, "4242")

      _, output = run("lock")

      expect(output).to include("systemctl restart user@<uid>.service")
    end
  end
end
