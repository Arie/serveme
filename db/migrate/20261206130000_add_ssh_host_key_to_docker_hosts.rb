# frozen_string_literal: true

class AddSshHostKeyToDockerHosts < ActiveRecord::Migration[8.1]
  def change
    add_column :docker_hosts, :ssh_host_key, :text
  end
end
