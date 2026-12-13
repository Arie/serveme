# typed: true
# frozen_string_literal: true

module HostHelperInstall
  HELPERS = [ "serveme-container", "serveme-firewall" ].freeze
  GATE = "serveme-ssh-gate"
  SOURCE_DIR = File.expand_path("../config/host_helpers", __dir__)
  INSTALL_DIR = "/usr/local/sbin"
  USERNAME = /\A[a-z_][a-z0-9_-]*\z/

  def self.script(username)
    raise ArgumentError, "invalid app user #{username.inspect}" unless username.to_s.match?(USERNAME) && username != "root"

    sudoers = "/etc/sudoers.d/serveme-helpers-#{username}"
    grant = "#{username} ALL=(root) NOPASSWD: #{HELPERS.map { |name| "#{INSTALL_DIR}/#{name}" }.join(', ')}"
    helpers = HELPERS.map do |name|
      path = "#{INSTALL_DIR}/#{name}"
      <<~SH
        echo '#{[ File.binread("#{SOURCE_DIR}/#{name}") ].pack('m0')}' | base64 -d > #{path}.new
        chown root:root #{path}.new
        chmod 0755 #{path}.new
        mv -f #{path}.new #{path}
      SH
    end

    # sudo skips files with a dot in sudoers.d
    <<~SH + helpers.join
      set -e
      echo '#{grant}' > #{sudoers}.new
      chown root:root #{sudoers}.new
      chmod 0440 #{sudoers}.new
      visudo -cf #{sudoers}.new
      mv -f #{sudoers}.new #{sudoers}
    SH
  end

  # The forced command for the app's own SSH keys: helper calls only, no shell.
  def self.gate_script
    path = "#{INSTALL_DIR}/#{GATE}"
    <<~SH
      echo '#{[ File.binread("#{SOURCE_DIR}/#{GATE}") ].pack('m0')}' | base64 -d > #{path}.new
      chown root:root #{path}.new
      chmod 0755 #{path}.new
      mv -f #{path}.new #{path}
    SH
  end
end
