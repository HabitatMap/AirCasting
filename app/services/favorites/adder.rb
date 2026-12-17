module Favorites
  class Adder
    def initialize(repository: FavoritesRepository.new)
      @repository = repository
    end

    def call(user:, target:)
      repository.add_on_top(user: user, target: target)

      Success.new(target)
    rescue ActiveRecord::InvalidForeignKey
      # Deleted between resolving and inserting.
      Failure.new(error_code: ErrorCodes::NOT_FOUND, message: 'Session or station not found')
    end

    private

    attr_reader :repository
  end
end
