# typed: true
# frozen_string_literal: true

class UsersController < ApplicationController
  def edit
    @user = current_user
    @vouchers = current_user.vouchers.includes(:product, :claimed_by).order(Voucher.arel_table[:claimed_at].not_eq(nil), Voucher.arel_table[:created_at].desc)
    @private_server = PrivateServer.new if @user.private_server_option?
  end

  def update
    if current_user.update(user_params)
      cookies.delete(:locale) if user_params[:locale] == ""
      I18n.locale = visitor_locale
      flash[:notice] = t(".saved")
    end
    redirect_to root_path
  end

  def unlink_discord
    if current_user.discord_uid.present?
      current_user.update!(discord_uid: nil)
      flash[:notice] = t(".unlinked")
    else
      flash[:alert] = t(".not_linked")
    end
    redirect_to settings_path
  end

  def steam_avatar
    user = User.find(params[:id])
    # Allowlisted: the size ends up in a symbol and the cache key
    size = params[:size] == "full" ? :full : :medium

    cache_key = "steam_avatar_#{user.id}_#{size}"

    cached_response = Rails.cache.fetch(cache_key, expires_in: 1.week) do
      begin
        avatar_url = user.steam_avatar_url(size)
        { avatar_url: avatar_url }
      rescue StandardError => e
        { error: e.message }
      end
    end

    if cached_response[:error]
      render json: cached_response, status: :unprocessable_content
    else
      render json: cached_response
    end
  end

  private

  def user_params
    params.require(:user).permit(:logs_tf_api_key, :demos_tf_api_key, :time_zone, :locale)
  end
end
