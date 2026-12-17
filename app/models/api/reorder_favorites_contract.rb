module Api
  class ReorderFavoritesContract < Dry::Validation::Contract
    params do
      required(:uuids).array(:string)
    end

    rule(:uuids) do
      seen = {}
      value.each_with_index do |uuid, i|
        normalized = uuid.downcase

        if seen.key?(normalized)
          key([:uuids, i]).failure(
            text: "duplicates the entry at index #{seen[normalized]}",
            code: 'duplicate',
            params: { index: seen[normalized] }
          )
        else
          seen[normalized] = i
        end
      end
    end
  end
end
