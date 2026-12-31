# typed: false
# frozen_string_literal: true

require "open3"
require "tmpdir"

module HostHelperRunner
  STUBBED = %w[iptables ip6tables docker timeout sleep].freeze

  # The hosts run Debian: bash 5 and GNU tools. macOS has bash 3.2 and BSD tools,
  # so there the scripts get Homebrew's bash, coreutils, findutils and gnu-sed.
  # Without all four the Mac's own are used, which is enough for some scripts:
  # serveme-builder and the two install scripts fail on them.
  MACOS = RbConfig::CONFIG["host_os"].include?("darwin")
  GNU_FORMULAE = %w[coreutils findutils gnu-sed].freeze

  def self.homebrew
    return unless MACOS

    [ ENV["HOMEBREW_PREFIX"], "/opt/homebrew", "/usr/local" ].compact.uniq.find do |prefix|
      File.executable?("#{prefix}/bin/bash") && GNU_FORMULAE.all? { |formula| Dir.exist?("#{prefix}/opt/#{formula}/libexec/gnubin") }
    end
  end

  HOMEBREW = homebrew
  warn "Host script specs: Homebrew's bash, #{GNU_FORMULAE.join(', ')} are not all installed, so some of them fail. Run `brew bundle`." if MACOS && HOMEBREW.nil?
  BASH = HOMEBREW ? "#{HOMEBREW}/bin/bash" : "/bin/bash"
  GNUBIN = HOMEBREW ? GNU_FORMULAE.map { |formula| "#{HOMEBREW}/opt/#{formula}/libexec/gnubin:" }.join : ""
  PATH = "#{GNUBIN}/usr/bin:/bin"

  # script is a helper's name or a path from the repository root
  def self.run(script, *args, stdin: "", fail_on: nil, fail_limit: nil, outputs: {}, remove_on: {}, signal_on: {}, base: nil, also_stub: [])
    Dir.mktmpdir do |dir|
      log = File.join(dir, "calls.log")
      stubs = File.join(dir, "stubs")
      Dir.mkdir(stubs)
      (STUBBED + also_stub).each { |name| write_executable(File.join(stubs, name), stub(name, log, fail_on, fail_limit, outputs, remove_on, signal_on)) }

      copy = File.join(dir, File.basename(script))
      write_executable(copy, sandboxed(script, stubs, base))

      stdout, stderr, status = Open3.capture3({ "PATH" => "#{stubs}:#{PATH}" }, copy, *args, stdin_data: stdin, unsetenv_others: true, pgroup: signal_on.any?)
      calls = File.exist?(log) ? File.readlines(log, chomp: true) : []
      [ calls, stderr, status.exitstatus, stdout ]
    end
  end

  # Without the rewrites the script would reach the real binaries and paths
  def self.sandboxed(script, stubs, base)
    path = script.include?("/") ? script : "config/host_helpers/#{script}"
    source = File.read(File.expand_path("../../#{path}", __dir__))
    require_single_assignment(script, source, "PATH")
    source = source.sub(/^PATH=/) { "PATH=#{stubs}:#{GNUBIN}" }.sub(%r{\A#!/bin/bash$}) { "#!#{BASH}" }
    return source unless base || source.match?(/^\s*(?:export\s+)?BASE=/)
    raise "#{script} needs a base directory" unless base

    require_single_assignment(script, source, "BASE")
    source.sub(/^BASE=.*$/) { "BASE=#{base}" }
  end

  def self.require_single_assignment(script, source, variable)
    return if source.scan(/^\s*(?:export\s+)?#{variable}=/).size == 1 && source.match?(/^#{variable}=/)

    raise "#{script} must set #{variable} exactly once"
  end

  def self.write_executable(path, content)
    File.write(path, content)
    File.chmod(0o755, path)
  end

  def self.stub(name, log, fail_on, fail_limit, outputs, remove_on, signal_on)
    <<~RUBY
      #!#{RbConfig.ruby} --disable-gems
      line = [ #{name.inspect}, *ARGV ].join(" ")
      File.write(#{log.inspect}, line + "\\n", mode: "a")
      if #{fail_on ? "#{fail_on.inspect}.match?(line)" : "false"}
        exit 1 if #{fail_limit ? "File.readlines(#{log.inspect}, chomp: true).grep(#{fail_on.inspect}).size <= #{fail_limit}" : "true"}
      end
      #{remove_on.inspect}.each { |pattern, path| File.delete(path) if pattern.match?(line) && File.exist?(path) }
      #{outputs.inspect}.each { |pattern, output| print output if pattern.match?(line) }
      #{signal_on.inspect}.each do |pattern, signal|
        next unless pattern.match?(line)
        trap(signal, "IGNORE")
        Process.kill(signal, 0)
      end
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

  private_class_method :sandboxed, :require_single_assignment, :write_executable, :stub
end
