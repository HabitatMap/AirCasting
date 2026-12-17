module Favorites
  Item =
    Struct.new(
      :source,
      :session_type,
      :uuid,
      :title,
      :provider,
      :latitude,
      :longitude,
      :time_zone,
      :device_model,
      :is_indoor,
      :tag_list,
      :is_active,
      :is_available,
      :streams,
      keyword_init: true,
    )
end
