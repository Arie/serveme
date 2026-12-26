# typed: false
# frozen_string_literal: true

require "maxmind/db"

if Rails.env.test?
  Geocoder.configure(
    ip_lookup: :maxmind_local
  )
else
  require "geocoder/lookups/geoip2"

  # Geocoder only knows hive_geoip2, which doesn't compile on Ruby 4.1, and maxminddb, which geocodes unknown IPs to 0,0
  class GeoipCityReader < MaxMind::DB
    alias_method :lookup, :get
  end

  module Geocoder
    module Lookup
      class Geoip2 < Base
        private

        def db_class
          GeoipCityReader
        end
      end
    end
  end

  Geocoder.configure(
    ip_lookup: :geoip2,
    cache: Rails.cache,
    geoip2: {
      lib: "maxmind/db",
      file: File.join(Rails.root, "doc", "GeoLite2-City.mmdb")
    }
  )
end
Geocoder::Lookup::Test.set_default_stub(
  [
    {
      "latitude" => 40.7143528,
      "longitude" => -74.0059731,
      "address" => "New York, NY, USA",
      "state" => "New York",
      "state_code" => "NY",
      "country" => "United States",
      "country_code" => "US"
    }
  ]
)
# Monkeypatch Geocoder so it caches maxmind local lookups
require "geocoder/lookups/maxmind_local"

module Geocoder
  module Lookup
    class MaxmindLocal < Base
      def results(query)
        if cache && ((out = cache[query]))
          @cache_hit = true
        else
          if configuration[:file]
            geoip_class = MaxMind::GeoIP2
            result = geoip_class.new(configuration[:file]).city(query.to_s)
            out = result.nil? ? [] : [ result.to_hash ]
          elsif configuration[:package] == :city
            addr = IPAddr.new(query.text).to_i
            q = "SELECT l.country, l.region, l.city, l.latitude, l.longitude
            FROM maxmind_geolite_city_location l WHERE l.loc_id = (SELECT b.loc_id FROM maxmind_geolite_city_blocks b
            WHERE b.start_ip_num <= #{addr} AND #{addr} <= b.end_ip_num)"
            out = format_result(q, %i[country_name region_name city_name latitude longitude])
          elsif configuration[:package] == :country
            addr = IPAddr.new(query.text).to_i
            q = "SELECT country, country_code FROM maxmind_geolite_country
            WHERE start_ip_num <= #{addr} AND #{addr} <= end_ip_num"
            out = format_result(q, %i[country_name country_code2])
          end
          cache[query] = out
          @cache_hit = false
        end
        out
      end

      def cache
        if @cache.nil? && ((store = configuration.cache))
          @cache = Geocoder::Cache.new(store, configuration.cache_prefix)
        end
        @cache
      end
    end
  end
end
