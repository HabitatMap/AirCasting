module Api
  # The complete set of the caller's threshold alerts on one fixed session or
  # government station — one entry per stream, each with an optional `above`
  # and `below` alert.
  #
  # Validated against the target (`option :target`, a ThresholdAlerts::Target)
  # so an unknown stream is a field error with a code, like every other shape
  # problem, rather than a separate failure path in the service.
  class ReplaceThresholdAlertsContract < Dry::Validation::Contract
    # Hours between emails. The only two values either shipped app ever sent,
    # and what the new app offers.
    FREQUENCIES = [1, 24].freeze

    option :target

    params do
      required(:alerts).array(:hash) do
        required(:sensor_name).filled(:string)
        optional(:above).maybe(:hash) do
          required(:threshold_value).filled(:float)
          required(:frequency).filled(:integer, included_in?: FREQUENCIES)
        end
        optional(:below).maybe(:hash) do
          required(:threshold_value).filled(:float)
          required(:frequency).filled(:integer, included_in?: FREQUENCIES)
        end
      end
    end

    rule(:alerts) do
      known = target.ids_by_name.keys.to_set
      seen = {}

      value.each_with_index do |alert, i|
        name = alert[:sensor_name]

        if seen.key?(name)
          key([:alerts, i, :sensor_name]).failure(
            text: "duplicates the entry at index #{seen[name]}",
            code: 'duplicate',
            params: { sensor_name: name, index: seen[name] },
          )
          next
        end
        seen[name] = i

        unless known.include?(name)
          key([:alerts, i, :sensor_name]).failure(
            text: "this #{target.noun} has no '#{name}' stream",
            code: 'not_found',
            params: { sensor_name: name },
          )
        end

        above, below = alert.values_at(:above, :below)
        next unless above && below
        next if below[:threshold_value] < above[:threshold_value]

        # Equal is refused too: with a reading strictly past either value
        # needed to fire, `below == above` can never be what anyone meant.
        key([:alerts, i, :below, :threshold_value]).failure(
          text: 'must be lower than above.threshold_value',
          code: 'too_large',
          params: { max: above[:threshold_value] },
        )
      end
    end
  end
end
