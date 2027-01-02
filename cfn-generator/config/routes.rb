Rails.application.routes.draw do
  # ヘルスチェック用エンドポイント（Docker / Kubernetes の死活監視で使用）
  get "up" => "rails/health#show", as: :rails_health_check
  # Prometheus スクレイプ用メトリクス公開エンドポイント
  get "metrics" => "metrics#show", as: :prometheus_metrics

  # APIのバージョン管理（将来 v2 を作っても既存連携を壊さない実務の定番構成）
  namespace :api do
    namespace :v1 do
      post "generate", to: "templates#generate"
      get "chaos", to: "chaos#show"
      post "chaos", to: "chaos#update"
    end
  end
end
