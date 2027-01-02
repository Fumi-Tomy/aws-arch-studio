module Api
  module V1
    class TemplatesController < ApplicationController
      rescue_from ChaosInjector::SimulatedFailureError, with: :render_simulated_failure

      # POST /api/v1/generate
      def generate
        params_hash = architecture_params
        @logged_architecture_name = params_hash[:name]
        @logged_fault_injected = ChaosInjector.apply!

        result = CfnBuilder.new(params_hash).call
        guardrail_passed = result.dig(:guardrails, :passed)
        @logged_guardrail_passed = guardrail_passed
        AppMetrics.record_template_generation(guardrail_passed: guardrail_passed)

        render json: result, status: :ok
      end

      private

      def render_simulated_failure(error)
        @logged_fault_injected = [ @logged_fault_injected, "error_500" ].compact.join(",")
        @logged_error_message = error.message
        Rails.logger.error("ChaosInjector fault triggered: #{error.message}")

        render json: {
          error: error.message,
          request_id: request.request_id
        }, status: :internal_server_error
      end

      def architecture_params
        return {} unless params[:architecture].present?

        params.require(:architecture).permit(
          :name,
          :description,
          canvas_data: [
            { vpc: %i[enabled cidr] },
            { resources: %i[id type subnet subscribe_to] }
          ],
          resources: %i[id type subnet subscribe_to]
        )
      end
    end
  end
end
