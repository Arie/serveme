# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe CloudServer do
  describe '#mark_ready!' do
    it 'updates cloud_status to ready' do
      server = create(:cloud_server, cloud_status: 'provisioning')
      server.mark_ready!
      expect(server.reload.cloud_status).to eq('ready')
    end
  end

  describe '#host_hostname' do
    it 'returns the docker host hostname for remote_docker servers' do
      docker_host = create(:docker_host, hostname: 'chi3.serveme.tf')
      server = create(:cloud_server, cloud_provider: 'remote_docker', cloud_location: docker_host.id.to_s, ip: '1.2.3.4')

      expect(server.host_hostname).to eq('chi3.serveme.tf')
    end

    it 'falls back to the ip for non-docker cloud servers' do
      server = create(:cloud_server, cloud_provider: 'hetzner', ip: '5.6.7.8')

      expect(server.host_hostname).to eq('5.6.7.8')
    end

    it 'falls back to the ip when the docker host no longer exists' do
      server = create(:cloud_server, cloud_provider: 'remote_docker', cloud_location: '999999', ip: '9.9.9.9')

      expect(server.host_hostname).to eq('9.9.9.9')
    end
  end

  describe '#public_ip' do
    it 'publishes the docker host hostname instead of the raw ip' do
      docker_host = create(:docker_host, hostname: 'ozfortress.serveme.tf')
      server = create(:cloud_server, cloud_provider: 'remote_docker', cloud_location: docker_host.id.to_s, ip: '51.161.198.146')

      expect(server.public_ip).to eq('ozfortress.serveme.tf')
    end

    it 'leaves the ip column numeric so resolved_ip still gets an address' do
      docker_host = create(:docker_host, hostname: 'ozfortress.serveme.tf')
      server = create(:cloud_server, cloud_provider: 'remote_docker', cloud_location: docker_host.id.to_s, ip: '51.161.198.146')

      expect(server.ip).to eq('51.161.198.146')
    end

    it 'falls back to the ip for non-docker cloud servers' do
      server = create(:cloud_server, cloud_provider: 'hetzner', ip: '5.6.7.8')

      expect(server.public_ip).to eq('5.6.7.8')
    end

    it 'publishes the hostname but keeps join urls numeric' do
      docker_host = create(:docker_host, hostname: 'ozfortress.serveme.tf')
      server = create(:cloud_server, cloud_provider: 'remote_docker', cloud_location: docker_host.id.to_s, ip: '51.161.198.146', port: '27125')
      server.update_column(:resolved_ip, '51.161.198.146')

      expect(server.public_ip).to eq('ozfortress.serveme.tf')
      expect(server.public_numeric_ip).to eq('51.161.198.146')
      expect(server.server_connect_url('8XS5ezDOkm')).to eq('steam://connect/51.161.198.146:27125/8XS5ezDOkm')
    end

    it 'still prefers the SDR address when the server is on SDR' do
      docker_host = create(:docker_host, hostname: 'ozfortress.serveme.tf')
      server = create(:cloud_server, cloud_provider: 'remote_docker', cloud_location: docker_host.id.to_s,
                                     ip: '51.161.198.146', sdr: true, last_sdr_ip: '169.254.1.59')

      expect(server.public_ip).to eq('169.254.1.59')
    end
  end

  describe '#ssh' do
    it 'uses explicit key auth with key_data, keys_only, and verify_host_key' do
      subject.stub(ip: '1.2.3.4')
      allow(subject).to receive(:cloud_ssh_private_key).and_return('fake-key')
      Net::SSH.should_receive(:start).with('1.2.3.4', 'tf2',
        hash_including(
          port: 22,
          key_data: [ 'fake-key' ],
          keys_only: true,
          non_interactive: true,
          verify_host_key: :never,
          timeout: 5,
          keepalive: true))
      subject.ssh
    end

    it 'raises when ip is 0.0.0.0' do
      subject.ip = '0.0.0.0'
      expect { subject.ssh }.to raise_error(RuntimeError, /no IP assigned yet/)
    end

    it 'raises when ip is blank' do
      subject.ip = nil
      expect { subject.ssh }.to raise_error(RuntimeError, /no IP assigned yet/)
    end
  end

  describe '#scp_command' do
    it 'includes -i flag for key-based auth' do
      allow(subject).to receive(:cloud_ssh_private_key).and_return('fake-key')
      expect(subject.send(:scp_command)).to match(/-i .+ -o StrictHostKeyChecking=no/)
    end

    it 'offers the previous key as well during a rotation' do
      allow(subject).to receive(:cloud_ssh_private_keys).and_return(%w[new-key old-key])
      expect(subject.send(:scp_command).scan('-i ').size).to eq(2)
    end
  end

  describe 'per-reservation ssh key' do
    let(:pem) { OpenSSL::PKey::RSA.new(1024).to_pem }

    it 'generates an RSA key when building for a location' do
      stub_const('CloudServer::SSH_KEY_BITS', 1024)
      server = described_class.build_for_location('hetzner', CloudProvider::Hetzner.locations.keys.first, rcon: 'secret')

      expect(server.cloud_ssh_key).to start_with('-----BEGIN RSA PRIVATE KEY-----')
      expect(server.cloud_ssh_public_key).to start_with('ssh-rsa ')
    end

    it 'stores the key encrypted' do
      server = create(:cloud_server, cloud_ssh_key: pem)

      expect(server.reload.cloud_ssh_key).to eq(pem)
      expect(server.read_attribute_before_type_cast(:cloud_ssh_key)).not_to include('PRIVATE KEY')
    end

    it 'connects with only its own key' do
      subject.stub(ip: '1.2.3.4', cloud_ssh_key: pem, cloud_ssh_host_key: "ssh-rsa #{[ OpenSSL::PKey::RSA.new(1024).to_blob ].pack('m0')}")
      Net::SSH.should_receive(:start).with('1.2.3.4', 'tf2', hash_including(key_data: [ pem ]))
      subject.ssh
    end
  end

  describe '#mark_destroyed!' do
    it 'marks the server destroyed and wipes its private key' do
      server = create(:cloud_server, cloud_status: 'ready', active: true, cloud_ssh_key: OpenSSL::PKey::RSA.new(1024).to_pem, cloud_ssh_host_key: 'ssh-rsa AAAA')

      server.mark_destroyed!
      server.reload

      expect(server.cloud_status).to eq('destroyed')
      expect(server.cloud_destroyed_at).to be_present
      expect(server.active).to be false
      expect(server.read_attribute_before_type_cast(:cloud_ssh_key)).to be_nil
      expect(server.cloud_ssh_host_key).to eq('ssh-rsa AAAA')
    end
  end

  it 'keeps the private key out of inspect' do
    server = build(:cloud_server, cloud_ssh_key: OpenSSL::PKey::RSA.new(1024).to_pem)
    expect(server.inspect).not_to include('PRIVATE KEY')
  end

  describe 'scp key files' do
    let(:server) { build(:cloud_server, ip: '1.2.3.4', cloud_ssh_port: 22003, cloud_ssh_key: OpenSSL::PKey::RSA.new(1024).to_pem, cloud_ssh_host_key: 'ssh-rsa AAAA') }

    it 'removes the key and known_hosts files after a copy, also when it fails' do
      paths = []
      allow(Kernel).to receive(:system) do |*argv|
        paths = [ argv[argv.index('-i') + 1], argv.find { |a| a.start_with?('UserKnownHostsFile=') }.split('=', 2).last ]
        expect(paths).to all(satisfy { |path| File.exist?(path) })
        false
      end

      expect(server.copy_from_server([ '/remote/file' ], '/tmp')).to be false
      expect(paths.size).to eq(2)
      expect(paths).to all(satisfy { |path| !File.exist?(path) })
    end
  end

  describe 'host key pinning' do
    let(:host_key) { OpenSSL::PKey::RSA.new(1024) }
    let(:public_key) { "ssh-rsa #{[ host_key.to_blob ].pack('m0')}" }

    it 'refuses a server with its own key that never reported a host key' do
      subject.stub(ip: '1.2.3.4', cloud_ssh_key: OpenSSL::PKey::RSA.new(1024).to_pem, cloud_ssh_host_key: nil)
      expect(Net::SSH).not_to receive(:start)

      expect { subject.ssh }.to raise_error(Net::SSH::HostKeyUnknown)
      expect { subject.send(:scp_command) }.to raise_error(Net::SSH::HostKeyUnknown)
    end

    it 'does not verify servers from before per-reservation keys' do
      subject.stub(ip: '1.2.3.4')
      Net::SSH.should_receive(:start).with('1.2.3.4', 'tf2', hash_including(verify_host_key: :never))
      subject.ssh
    end

    it 'verifies against the reported host key' do
      subject.stub(ip: '1.2.3.4', cloud_ssh_host_key: public_key)
      Net::SSH.should_receive(:start).with('1.2.3.4', 'tf2', hash_including(verify_host_key: an_instance_of(PinnedHostKeyVerifier)))
      subject.ssh
    end

    it 'makes scp check the reported host key' do
      subject.stub(ip: '1.2.3.4', cloud_ssh_port: 22003, cloud_ssh_host_key: public_key)
      allow(subject).to receive(:cloud_ssh_private_keys).and_return(%w[key])
      command = subject.send(:scp_command)

      expect(command).to include('-o StrictHostKeyChecking=yes')
      expect(File.read(command[/UserKnownHostsFile=(\S+)/, 1])).to eq("[1.2.3.4]:22003 #{public_key}\n")
    end
  end

  describe 'cloud key rotation' do
    before do
      allow(Rails.application.credentials).to receive(:dig).and_call_original
      allow(Rails.application.credentials).to receive(:dig).with(:cloud_servers, :ssh_private_key).and_return('new-key')
      allow(Rails.application.credentials).to receive(:dig).with(:cloud_servers, :ssh_private_key_previous).and_return('old-key')
    end

    it 'tries the current key first, then the previous one' do
      subject.stub(ip: '1.2.3.4')
      allow(subject).to receive(:cloud_ssh_private_key_from_file).and_return(nil)
      Net::SSH.should_receive(:start).with('1.2.3.4', 'tf2', hash_including(key_data: %w[new-key old-key]))
      subject.ssh
    end

    it 'exposes both keys for docker host connections' do
      expect(described_class.ssh_private_keys).to eq(%w[new-key old-key])
    end
  end

  describe '#find_process_id' do
    it 'finds correct pid for regular servers' do
      subject.stub(port: '27015')
      subject.stub(team_comtress_server?: false)
      subject.should_receive(:execute).with("ps ux | grep port | grep #{subject.port} | grep srcds_linux | grep -v grep | grep -v ruby | awk '{print $2}'")
      subject.find_process_id
    end
  end

  describe '#demos' do
    it 'finds the demo files' do
      subject.stub(:shell_output_to_array)
      subject.stub(tf_dir: 'foo')
      subject.should_receive(:execute).with("ls #{subject.tf_dir}/*.dem")
      subject.demos
    end
  end

  describe '#logs' do
    it 'finds the log files' do
      subject.stub(:shell_output_to_array)
      subject.stub(tf_dir: 'foo')
      subject.should_receive(:execute).with("ls #{subject.tf_dir}/logs/*.log")
      subject.logs
    end
  end

  describe '#restart' do
    it 'sends the software termination signal to the process' do
      subject.stub(process_id: 1337)
      subject.should_receive(:execute).with("kill -15 #{subject.process_id}")
      subject.restart
    end
  end

  describe '.next_available_docker_port' do
    it 'returns 27015 when no docker servers exist' do
      expect(CloudServer.next_available_docker_port).to eq(27015)
    end

    it 'returns the next port when 27015 is in use' do
      create(:cloud_server, cloud_provider: 'docker', port: '27015', cloud_status: 'ready', cloud_location: 'local')
      expect(CloudServer.next_available_docker_port).to eq(27025)
    end

    it 'skips ports that are in use' do
      create(:cloud_server, cloud_provider: 'docker', port: '27015', cloud_status: 'ready', cloud_location: 'local')
      create(:cloud_server, cloud_provider: 'docker', port: '27025', cloud_status: 'provisioning', cloud_location: 'local')
      expect(CloudServer.next_available_docker_port).to eq(27035)
    end

    it 'reuses ports from destroyed servers' do
      create(:cloud_server, cloud_provider: 'docker', port: '27015', cloud_status: 'destroyed', cloud_location: 'local')
      expect(CloudServer.next_available_docker_port).to eq(27015)
    end

    it 'ignores non-docker providers' do
      create(:cloud_server, cloud_provider: 'hetzner', port: '27015', cloud_status: 'ready', cloud_location: 'local')
      expect(CloudServer.next_available_docker_port).to eq(27015)
    end

    it 'fills gaps in port allocation' do
      create(:cloud_server, cloud_provider: 'docker', port: '27015', cloud_status: 'ready', cloud_location: 'local')
      create(:cloud_server, cloud_provider: 'docker', port: '27035', cloud_status: 'ready', cloud_location: 'local')
      expect(CloudServer.next_available_docker_port).to eq(27025)
    end
  end

  describe '#supports_mitigations?' do
    it 'returns true for non-docker providers' do
      subject.cloud_provider = "hetzner"
      expect(subject.supports_mitigations?).to be true
    end

    it 'returns true for docker provider' do
      subject.cloud_provider = "docker"
      expect(subject.supports_mitigations?).to be true
    end

    it 'returns true for remote_docker provider' do
      subject.cloud_provider = "remote_docker"
      expect(subject.supports_mitigations?).to be true
    end
  end

  describe '#mitigation_ssh_exec' do
    it 'SSHs to the docker host for remote_docker provider' do
      docker_host = create(:docker_host)
      subject.cloud_provider = "remote_docker"
      subject.cloud_location = docker_host.id.to_s

      ssh_session = double
      expect(Net::SSH).to receive(:start).with(docker_host.hostname, "tf2", hash_including(timeout: 5)).and_yield(ssh_session)
      expect(ssh_session).to receive(:exec!).with("test command").and_yield(nil, :stdout, "output")

      result = subject.mitigation_ssh_exec("test command")
      expect(result).to eq("output")
    end

    it 'runs locally for docker provider' do
      subject.cloud_provider = "docker"
      expect(Open3).to receive(:capture3).with("test command").and_return([ "output", "", double ])

      result = subject.mitigation_ssh_exec("test command")
      expect(result).to eq("output")
    end

    it 'falls back to regular ssh_exec for other providers' do
      subject.cloud_provider = "hetzner"
      expect(subject).to receive(:ssh_exec).with("test command", log_stderr: false).and_return("output")

      result = subject.mitigation_ssh_exec("test command")
      expect(result).to eq("output")
    end
  end

  describe '#uses_async_cleanup?' do
    it 'returns true' do
      expect(subject.uses_async_cleanup?).to be true
    end
  end

  describe '.next_available_port_for' do
    context 'with remote_docker provider' do
      let(:docker_host) { create(:docker_host, start_port: 27115) }

      it 'returns start_port when no servers exist' do
        expect(CloudServer.next_available_port_for('remote_docker', docker_host.id.to_s)).to eq(27115)
      end

      it 'returns the next port when start_port is in use' do
        create(:cloud_server, cloud_provider: 'remote_docker', port: '27115', cloud_status: 'ready', cloud_location: docker_host.id.to_s)
        expect(CloudServer.next_available_port_for('remote_docker', docker_host.id.to_s)).to eq(27125)
      end

      it 'reuses ports from destroyed servers' do
        create(:cloud_server, cloud_provider: 'remote_docker', port: '27115', cloud_status: 'destroyed', cloud_location: docker_host.id.to_s)
        expect(CloudServer.next_available_port_for('remote_docker', docker_host.id.to_s)).to eq(27115)
      end

      it 'scopes by cloud_location' do
        other_host = create(:docker_host, start_port: 27015, ip: '10.0.0.2')
        create(:cloud_server, cloud_provider: 'remote_docker', port: '27115', cloud_status: 'ready', cloud_location: docker_host.id.to_s)
        expect(CloudServer.next_available_port_for('remote_docker', other_host.id.to_s)).to eq(27015)
      end
    end
  end

  describe '#zip_file_creator_class' do
    it 'returns DownloadThenZipFileCreator' do
      expect(subject.zip_file_creator_class).to eq(DownloadThenZipFileCreator)
    end
  end
end
