# frozen_string_literal: true

class AddCloudSshKeysToServers < ActiveRecord::Migration[8.1]
  def change
    add_column :servers, :cloud_ssh_key, :text
    add_column :servers, :cloud_ssh_host_key, :text
  end
end
