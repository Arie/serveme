# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe RconHelper do
  let(:host_class) { Class.new { include RconHelper } }
  let(:instance) { host_class.new }

  describe '#clean_rcon' do
    it 'replaces leading map command with changelevel' do
      expect(instance.clean_rcon('map cp_badlands')).to eql 'changelevel cp_badlands'
      expect(instance.clean_rcon('    map cp_badlands')).to eql 'changelevel cp_badlands'
    end

    it 'replaces leading rcon command with empty string' do
      expect(instance.clean_rcon('rcon say hello')).to eql 'say hello'
      expect(instance.clean_rcon('   rcon say hello')).to eql 'say hello'
    end
  end

  describe '#rcon_command_description', type: :helper do
    let(:suggestions) do
      RconAutocomplete.commands_to_suggest + RconAutocomplete.deep_complete_commands + RconAutocomplete.commands_with_values + RconAutocomplete.new.autocomplete('!e')
    end

    it 'keeps the English description' do
      expect(suggestions.map { |suggestion| helper.rcon_command_description(suggestion) }).to eq(suggestions.pluck(:description))
    end

    it 'has a translation of every command' do
      Locales::TRANSLATED.each do |locale|
        untranslated = suggestions.pluck(:command).reject { |command| I18n.exists?(command.delete_prefix('!'), locale, scope: :rcon_commands) }
        expect(untranslated).to eq([])
      end
    end

    it 'describes a command with a value' do
      I18n.with_locale(:de) do
        expect(helper.rcon_command_description(command: 'mp_timelimit 30', description: 'Set the map time limit')).to eq('Zeitlimit der Map festlegen')
      end
    end
  end
end
