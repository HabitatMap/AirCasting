module Api
  module V3
    # GET and PUT of the caller's threshold alerts on one target — a fixed
    # session or a government station — both directions at once: GET reads
    # them, PUT replaces them. A stream left out of the PUT body loses its
    # alerts; the body is the complete set.
    #
    # The including controller sets `@target` (a ThresholdAlerts::Target) in
    # `load_target`, or renders a 404 there.
    module ThresholdAlertsActions
      extend ActiveSupport::Concern

      included do
        before_action :authenticate_user_from_bearer_token
        before_action :require_authentication!
        before_action :load_target
      end

      def show
        render json: serializer.call(@target.alerts_of(current_user), @target), status: :ok
      end

      def update
        contract = Api::ReplaceThresholdAlertsContract.new(target: @target).call(payload)
        return render_validation_error(contract.errors) if contract.failure?

        result = ::ThresholdAlerts::Replacer.new.call(
          user: current_user,
          target: @target,
          alerts: contract.to_h[:alerts],
        )
        return render_failure(result) unless result.success?

        render json: serializer.call(result.value[:alerts], @target), status: :ok
      end

      private

      # The including controller's own definition takes precedence over this one.
      def load_target
        raise NotImplementedError, "#{self.class} must define load_target"
      end

      # Route and wrapper params are stripped by the contract.
      def payload
        params.to_unsafe_h.deep_symbolize_keys
      end

      def serializer
        @serializer ||= ::ThresholdAlerts::Serializer.new
      end
    end
  end
end
