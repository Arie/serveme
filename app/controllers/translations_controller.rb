# typed: true
# frozen_string_literal: true

class TranslationsController < ApplicationController
  before_action :require_language_reviewer
  before_action :set_language

  def index
    @sections = @list.sections
    @section = @sections.include?(params[:section]) ? params[:section] : @sections.first
    @texts = @list.in_section(@section)

    respond_to do |format|
      format.html
      format.csv { send_data @list.to_csv, filename: "translations-#{@language}-#{Date.current}.csv" }
    end
  end

  def create
    text = @list.find(params[:key])
    return head :not_found unless text

    edit = TranslationEdit.new(user: current_user, locale: @language, key: text.key, original: text.original, value: params[:value].to_s)
    saved = edit.value == text.value || edit.save
    text = TranslationList.new(@language).find(text.key)

    render partial: "text", locals: { text: text, language: @language, saved: saved }, status: saved ? :ok : :unprocessable_content
  end

  private

  def require_language_reviewer
    redirect_to root_path unless current_user.admin? || current_user.language_reviewer?
  end

  def set_language
    @language = Locales::TRANSLATED.map(&:to_s).find { |locale| locale == params[:language] } || Locales::TRANSLATED.first.to_s
    @list = TranslationList.new(@language)
  end
end
