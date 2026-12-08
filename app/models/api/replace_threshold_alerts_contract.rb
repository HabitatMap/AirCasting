module Api
  # The complete set of the caller's threshold alerts on one fixed session —
  # one entry per stream, each with an optional `above` and `below` alert.
  #
  # Validated against the session (`option :session`) so an unknown stream is a
  # field error with a code, like every other shape problem, rather than a
  # separate failure path in the service.
  class ReplaceThresholdAlertsContract < Dry::Validation::Contract
    # Hours between emails. The only two values either shipped app ever sent,
    # and what the new app offers.
    FREQUENCIES = [1, 24].freeze

    option :session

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
      known = session.streams.pluck(:sensor_name).to_set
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
            text: "this session has no '#{name}' stream",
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
