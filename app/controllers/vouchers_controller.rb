# typed: true
# frozen_string_literal: true

class VouchersController < ApplicationController
  skip_before_action :redirect_if_country_banned

  def new
    @voucher = Voucher.find_voucher(params[:code]) if params[:code]
    @voucher ||= Voucher.new
    flash[:alert] = t(".already_used") if @voucher.claimed?
  end

  def create
    respond_to do |format|
      format.html do
        code = params.require(:voucher).require(:code)
        @voucher = Voucher.unclaimed.find_voucher(code)
        if @voucher
          @voucher.claim!(current_user)
          flash[:notice] = t(".activated", product: @voucher.product.name)
          redirect_to root_path
        else
          flash[:alert] = t(".invalid")
          @voucher = Voucher.new
          render :new, status: :unprocessable_content
        end
      end
    end
  end
end
