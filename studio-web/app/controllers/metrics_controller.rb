# Prometheus サーバーが定期収集（スクレイプ）する /metrics エンドポイント
class MetricsController < ApplicationController
  def show
    render plain: AppMetrics.export_text,
           content_type: Prometheus::Client::Formats::Text::CONTENT_TYPE
  end
end
