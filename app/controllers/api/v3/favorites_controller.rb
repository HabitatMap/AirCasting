module Api
  module V3
    class FavoritesController < BaseController
      before_action :authenticate_user_from_bearer_token
      before_action :require_authentication!

      def index
        render json: list, status: :ok
      end

      def update
        target = ::Favorites::TargetResolver.new.call(user: current_user, uuid: params[:uuid])
        return not_found unless target

        result = ::Favorites::Adder.new.call(user: current_user, target: target)
        return render_failure(result) unless result.success?

        item = ::Favorites::ListQuery.new.call(user: current_user, only: target).first
        return not_found unless item

        render json: serializer.call([item]).first, status: :ok
      end

      def destroy
        ::Favorites::Remover.new.call(user: current_user, uuid: params[:uuid])
        head :no_content
      end

      def order
        contract = Api::ReorderFavoritesContract.new.call(
          params.to_unsafe_h.deep_symbolize_keys.slice(:uuids),
        )
        return render_validation_error(contract.errors) if contract.failure?

        ::Favorites::Reorderer.new.call(user: current_user, uuids: contract[:uuids])
        render json: list, status: :ok
      end

      private

      def list
        { favorites: serializer.call(::Favorites::ListQuery.new.call(user: current_user)) }
      end

      def serializer
        @serializer ||= ::Favorites::Serializer.new
      end

      def not_found
        render_error(::Favorites::ErrorCodes::NOT_FOUND, 'Session or station not found')
      end
    end
  end
end
