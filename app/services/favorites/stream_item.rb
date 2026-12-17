module Favorites
  # `parameter`, as in Explore::StreamItemRich, is what Explore::StreamOrder sorts.
  StreamItem =
    Struct.new(
      :id,
      :sensor_name,
      :parameter,
      :unit_symbol,
      :last_value,
      :last_measured_at,
      :average_value,
      keyword_init: true,
    )
end
