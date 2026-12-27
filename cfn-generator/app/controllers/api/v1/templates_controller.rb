module Api
  module V1
    class TemplatesController < ApplicationController
      # POST /api/v1/generate
      def generate
        result = CfnBuilder.new(architecture_params).call
        render json: result, status: :ok
      end

      private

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
