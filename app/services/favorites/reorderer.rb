module Favorites
  # Lenient, since another device may have changed the list meanwhile: unknown
  # uuids are ignored, favourites left out keep their order below the listed ones.
  class Reorderer
    def initialize(repository: FavoritesRepository.new)
      @repository = repository
    end

    def call(user:, uuids:)
      current = repository.uuids_by_id(user: user)
      id_by_uuid = current.invert
      listed = uuids.map { |uuid| id_by_uuid[uuid.to_s.downcase] }.compact.uniq

      repository.rewrite_positions(user: user, ids: listed + (current.keys - listed))
    end

    private

    attr_reader :repository
  end
end
