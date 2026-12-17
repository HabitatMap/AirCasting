module Favorites
  class Remover
    def initialize(repository: FavoritesRepository.new)
      @repository = repository
    end

    def call(user:, uuid:)
      repository.delete_by_uuid(user: user, uuid: uuid)
    end

    private

    attr_reader :repository
  end
end
