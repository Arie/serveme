# typed: false
# frozen_string_literal: true

require "open3"
require "tmpdir"

module HostHelperRunner
  STUBBED = %w[iptables docker timeout].freeze

  def self.run(script_name, *args, stdin: "", fail_on: nil, outputs: {})
    Dir.mktmpdir do |dir|
      log = File.join(dir, "calls.log")
      stubs = File.join(dir, "stubs")
      Dir.mkdir(stubs)
      STUBBED.each { |name| write_executable(File.join(stubs, name), stub(name, log, fail_on, outputs)) }

      script = File.join(dir, script_name)
      write_executable(script, sandboxed(script_name, stubs))

      stdout, stderr, status = Open3.capture3({ "PATH" => "#{stubs}:/usr/bin:/bin" }, script, *args, stdin_data: stdin, unsetenv_others: true)
      calls = File.exist?(log) ? File.readlines(log, chomp: true) : []
      [ calls, stderr, status.exitstatus, stdout ]
    end
  end

  # Without the PATH rewrite the script would reach the real binaries
  def self.sandboxed(script_name, stubs)
    source = File.read(File.expand_path("../../config/host_helpers/#{script_name}", __dir__))
    raise "#{script_name} must set PATH exactly once" unless source.scan(/^\s*(?:export\s+)?PATH=/).size == 1 && source.match?(/^PATH=/)

    source.sub(/^PATH=/) { "PATH=#{stubs}:" }
  end

  def self.write_executable(path, content)
    File.write(path, content)
    File.chmod(0o755, path)
  end

  def self.stub(name, log, fail_on, outputs)
    <<~RUBY
      #!#{RbConfig.ruby} --disable-gems
      line = [ #{name.inspect}, *ARGV ].join(" ")
      File.write(#{log.inspect}, line + "\\n", mode: "a")
      exit 1 if #{fail_on ? "#{fail_on.inspect}.match?(line)" : "false"}
      #{outputs.inspect}.each { |pattern, output| print output if pattern.match?(line) }
      if #{name == "timeout"}
        args = ARGV.dup
        while args.first&.start_with?("-")
          args.shift if %w[-k -s --kill-after --signal].include?(args.shift)
        end
        args.shift
        exec(*args)
      end
    RUBY
  end

  private_class_method :sandboxed, :write_executable, :stub
end
