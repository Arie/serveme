# typed: strict
# frozen_string_literal: true

require "shellwords"

module HostHelper
  extend T::Sig

  CONTAINER = "/usr/local/sbin/serveme-container"
  FIREWALL = "/usr/local/sbin/serveme-firewall"
  # sudo prints this and runs the command anyway
  HARMLESS_SUDO_WARNING = "sudo: unable to resolve host"

  # No args means there is nothing for the helper to do.
  sig { params(helper: String, args: T::Array[String], fallback: String, stdin_lines: T::Array[String]).returns(String) }
  def self.command(helper, args, fallback:, stdin_lines: [])
    raise ArgumentError, "stdin line contains a newline" if stdin_lines.any? { |line| line.match?(/[\r\n]/) }

    call = args.empty? ? ":" : "sudo -n #{helper} #{args.shelljoin}"
    call = "printf '%s\\n' #{stdin_lines.shelljoin} | #{call}" if stdin_lines.any?

    "if [ -x #{helper} ]; then #{call}; else #{fallback}\nfi"
  end

  sig { params(output: String).returns(T::Boolean) }
  def self.refused?(output)
    without_warnings(output).each_line.any? { |line| line.start_with?("sudo:", "Sorry, user ", "serveme-container:", "serveme-firewall:", "serveme-ssh-gate:") }
  end

  sig { params(output: String).returns(String) }
  def self.without_warnings(output)
    output.each_line.reject { |line| line.start_with?(HARMLESS_SUDO_WARNING) }.join
  end
end
