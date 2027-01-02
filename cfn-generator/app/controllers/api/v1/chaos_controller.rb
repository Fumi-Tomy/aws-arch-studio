require "socket"

module Api
  module V1
    # ローカルK8s上での障害対応訓練（Step 4）で疑似障害（遅延・500エラー率）を切り替えるAPI
    class ChaosController < ApplicationController
      # GET /api/v1/chaos
      def show
        render json: ChaosInjector.current_config.merge(host: Socket.gethostname), status: :ok
      end

      # POST /api/v1/chaos
      def update
        unless ChaosInjector.enabled?
          render json: { error: "Chaos injection API is disabled (set CHAOS_ENABLED=true)" },
                 status: :forbidden
          return
        end

        updated = ChaosInjector.configure!(
          delay_ms: params[:delay_ms],
          error_rate: params[:error_rate]
        )
        Rails.logger.warn(
          "ChaosInjector configuration updated: delay_ms=#{updated[:delay_ms]}, error_rate=#{updated[:error_rate]}"
        )
        render json: updated.merge(host: Socket.gethostname), status: :ok
      end
    end
  end
end
