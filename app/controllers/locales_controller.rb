# typed: true
# frozen_string_literal: true

class LocalesController < ApplicationController
  skip_before_action :authenticate_user!
  skip_before_action :redirect_if_country_banned
  skip_before_action :store_current_location

  def update
    if Locales::NAMES.key?(params[:locale])
      cookies[:locale] = { value: params[:locale], expires: 1.year, same_site: :lax }
      current_user&.update(locale: params[:locale])
    end
    redirect_back_or_to root_path
  end
end
