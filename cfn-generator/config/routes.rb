Rails.application.routes.draw do
  # ヘルスチェック用エンドポイント（Docker / Kubernetes の死活監視で使用）
  get "up" => "rails/health#show", as: :rails_health_check

  # APIのバージョン管理（将来 v2 を作っても既存連携を壊さない実務の定番構成）
  namespace :api do
    namespace :v1 do
      post "generate", to: "templates#generate"
    end
  end
end
