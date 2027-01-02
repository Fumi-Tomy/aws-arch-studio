Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "metrics" => "metrics#show", as: :prometheus_metrics

  # トップ画面（http://localhost:3000）を ArchitecturesController#index に設定
  root "architectures#index"

  # RESTfulルーティング（一覧表示・作成・削除）
  resources :architectures, only: %i[index create destroy]
end
