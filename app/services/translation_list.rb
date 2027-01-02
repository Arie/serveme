# typed: true
# frozen_string_literal: true

require "csv"

# The texts of one language as they are in config/locales, with the reviewers' edits on top.
class TranslationList
  Text = Struct.new(:section, :key, :english, :original, :edit) do
    def value
      edit&.value || original
    end

    def frame_id
      "translation_#{key.tr('.', '_')}"
    end
  end

  # Date formats and standard Rails errors
  SKIPPED_SECTIONS = %w[rails].freeze

  def initialize(locale)
    @locale = locale.to_s
  end

  def sections
    texts.map(&:section).uniq
  end

  def in_section(section)
    texts.select { |text| text.section == section }
  end

  def find(key)
    texts.find { |text| text.key == key }
  end

  def edited
    texts.select(&:edit)
  end

  def to_csv
    CSV.generate do |csv|
      csv << %w[key english old new edited_by steam_id edited_at]
      edited.each do |text|
        user = text.edit.user
        csv << [ text.key, text.english, text.original, text.value, user.nickname, user.uid, text.edit.created_at.utc.iso8601 ]
      end
    end
  end

  private

  def texts
    @texts ||= Rails.root.glob("config/locales/#{@locale}/**/*.yml").sort.flat_map do |file|
      section = file.basename(".yml").to_s
      next [] if SKIPPED_SECTIONS.include?(section)

      flatten(YAML.load_file(file).fetch(@locale)).map do |key, original|
        Text.new(section, key, english[key], original, current_edit(key, original))
      end
    end
  end

  # An edit is done once the locale file has changed, whether to its value or to something else
  def current_edit(key, original)
    edit = latest_edits[key]
    edit if edit && edit.original == original && edit.value != original
  end

  def latest_edits
    @latest_edits ||= TranslationEdit.includes(:user).where(locale: @locale).order(:id).index_by(&:key)
  end

  def english
    @english ||= Rails.root.glob("config/locales/{en/**/*,*.en}.yml").map { |file| flatten(YAML.load_file(file).fetch("en")) }.reduce({}, :merge)
  end

  def flatten(hash, prefix = nil)
    hash.each_with_object({}) do |(key, value), flat|
      path = [ prefix, key ].compact.join(".")
      case value
      when Hash then flat.merge!(flatten(value, path))
      when String then flat[path] = value.strip
      end
    end
  end
end
