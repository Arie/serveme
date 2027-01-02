# typed: false
# frozen_string_literal: true

class MapUploadsController < ApplicationController
  skip_before_action :authenticate_user!, only: :index
  before_action :require_donator, only: %i[new create presigned_url complete]
  before_action :require_admin, only: :destroy


  def new
    @map_upload = MapUpload.new
  end

  def index
    respond_to do |format|
      format.html do
        if current_admin
          redirect_to admin_maps_path(params.permit(:sort_by))
        else
          @map_statistics = MapUpload.map_statistics
          @bucket_objects = sort_bucket_objects(MapUpload.bucket_objects, @map_statistics, params[:sort_by])
          render :index
        end
      end
    end
  end

  def create
    respond_to do |format|
      format.html do
        if params[:map_upload].nil?
          @map_upload = MapUpload.new
          return render :new, status: :unprocessable_content
        end

        @map_upload = MapUpload.new(params[:map_upload].permit(:file))
        @map_upload.user = current_user

        if @map_upload.save
          flash[:notice] = t(".uploaded")
          redirect_to new_map_upload_path
        else
          render :new, status: :unprocessable_content
        end
      end
    end
  end

  def presigned_url
    return render json: { error: t("map_uploads.errors.missing_filename") }, status: :bad_request unless params[:filename].present?

    filename = params[:filename]

    unless filename.end_with?(".bsp")
      return render json: { error: t("map_uploads.errors.bsp_only") }, status: :unprocessable_content
    end

    begin
      MapUpload.sanitize_map_name(filename.delete_suffix(".bsp"))
    rescue ArgumentError
      return render json: { error: t("map_uploads.errors.invalid_filename") }, status: :bad_request
    end

    if ActiveStorage::Blob.service.exist?("maps/#{filename}")
      return render json: { error: t("map_uploads.errors.map_exists") }, status: :unprocessable_content
    end

    if MapUpload.blacklisted_type?(filename)
      return render json: { error: t("map_uploads.errors.game_type_not_allowed") }, status: :unprocessable_content
    end

    # The browser uploads to a quarantine key that isn't served or listed;
    # #complete validates it and only then copies it into maps/.
    key = MapUpload.pending_key_for(filename)
    begin
      presigned_data = generate_presigned_url(key)
      Rails.cache.write(pending_upload_cache_key(key), current_user.id, expires_in: PRESIGNED_URL_EXPIRY + 1.hour)
      render json: {
        url: presigned_data[:url],
        method: presigned_data[:method],
        key: key,
        generated_at: Time.current.iso8601,
        expires_at: PRESIGNED_URL_EXPIRY.from_now.iso8601
      }
    rescue => e
      Rails.logger.error "Error generating presigned URL: #{e.message}"
      render json: { error: t("map_uploads.errors.no_upload_url") }, status: :internal_server_error
    end
  end

  def complete
    key = params[:key]
    filename = params[:filename]

    return render json: { error: t("map_uploads.errors.missing_parameters") }, status: :bad_request unless key.present? && filename.present?

    unless MapUpload.pending_key_for?(key, filename)
      return render json: { error: t("map_uploads.errors.key_mismatch") }, status: :bad_request
    end

    unless Rails.cache.read(pending_upload_cache_key(key)) == current_user.id
      return render json: { error: t("map_uploads.errors.unknown_upload") }, status: :bad_request
    end

    result = MapUpload.create_from_direct_upload(user: current_user, pending_key: key, filename: filename)
    Rails.cache.delete(pending_upload_cache_key(key)) if result[:success]

    if result[:success]
      render json: { message: t(".completed") }
    else
      render json: { error: result[:error] }, status: :unprocessable_content
    end
  end

  def destroy
    respond_to do |format|
      format.html do
        begin
          MapUpload.delete_bucket_object(params[:id])
        rescue ArgumentError
          flash[:alert] = "Invalid map name"
          redirect_to maps_path and return
        end
        @bucket_objects = MapUpload.bucket_objects
        @map_statistics = MapUpload.map_statistics
        flash[:notice] = "Map #{params[:id]} deleted"

        redirect_to maps_path
      end
    end
  end

  private

  PRESIGNED_URL_EXPIRY = 15.minutes

  def pending_upload_cache_key(key)
    "pending_map_upload:#{key}"
  end

  def sort_bucket_objects(objects, statistics, sort_by)
    sort_by_attribute = friendly_sort_name_to_attribute(sort_by)
    sort_by_object = if %i[map_name size].include?(sort_by_attribute)
                       :self
    else
                       :statistics
    end
    maybe_reverse(
      objects.sort do |a, b|
        if sort_by_object == :self
          if a[sort_by_attribute] && b[sort_by_attribute]
            a[sort_by_attribute] <=> b[sort_by_attribute]
          else
            # Keep entries without a value last, also after maybe_reverse
            i = a[sort_by_attribute] ? -1 : 1
            reversed_attribute?(sort_by_attribute) ? i * -1 : i
          end
        else
          stat_a = statistics[a[:map_name]] && statistics[a[:map_name]][sort_by_attribute].to_i
          stat_b = statistics[b[:map_name]] && statistics[b[:map_name]][sort_by_attribute].to_i
          if stat_a && stat_b
            stat_a <=> stat_b
          else
            i = (stat_a ? -1 : 1)
            if reversed_attribute?(sort_by_attribute)
              i * -1
            else
              i
            end
          end
        end
      end, sort_by_attribute
    )
  end

  def friendly_sort_name_to_attribute(sort_by)
    case sort_by
    when "times-played"
      :times_played
    when "first-played"
      :first_played
    when "last-played"
      :last_played
    when "size"
      :size
    else
      :map_name
    end
  end

  def maybe_reverse(objects, attribute)
    if reversed_attribute?(attribute)
      objects.reverse
    else
      objects
    end
  end

  def reversed_attribute?(attribute)
    %i[times_played last_played size].include?(attribute)
  end

  def generate_presigned_url(key)
    s3_resource = ActiveStorage::Blob.service.client
    s3_client = s3_resource.client

    bucket_name = Rails.application.credentials.dig(:cloudflare, :bucket)

    bucket = s3_resource.bucket(bucket_name)
    object = bucket.object(key)

    presigned_url = object.presigned_url(
      :put,
      expires_in: PRESIGNED_URL_EXPIRY.to_i,
      content_type: "application/octet-stream",
      whitelist_headers: [ "content-type", "x-amz-content-sha256" ]
    )

    {
      url: presigned_url,
      method: "PUT"
    }
  end
  def resolve_layout
    return "application_v2" if beta_active?

    action_name == "index" ? "maps" : nil
  end
end
