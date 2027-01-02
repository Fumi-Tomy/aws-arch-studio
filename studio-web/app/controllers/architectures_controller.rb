class ArchitecturesController < ApplicationController
  # GET /
  def index
    @presets = Architecture::PRESETS
    @architectures = Architecture.order(created_at: :desc)
    @selected_architecture =
      if params[:selected_id].present?
        @architectures.find_by(id: params[:selected_id])
      else
        @architectures.first
      end
  end

  # POST /architectures
  def create
    @logged_preset_key = params[:preset_key].to_s
    preset = Architecture::PRESETS[@logged_preset_key]
    unless preset
      redirect_to root_path, alert: "指定されたプリセットが見つかりません。"
      return
    end

    # 1. 別コンテナ cfn-generator のAPIを呼び出してCFn生成＆ガードレール診断を実行！
    #    X-Request-Id を引き継ぐことで、2つのコンテナのログを同じ request_id で追跡できる
    api_result = CfnGeneratorClient.generate(
      name: preset[:name],
      description: preset[:description],
      canvas_data: preset[:canvas_data],
      request_id: request.request_id
    )

    # 2. 返ってきた結果を PostgreSQL に保存！
    architecture = Architecture.create!(
      name: preset[:name],
      description: preset[:description],
      canvas_data: preset[:canvas_data],
      cfn_yaml: api_result[:cfn_yaml],
      guardrail_passed: api_result.dig(:guardrails, :passed),
      guardrail_warnings: api_result.dig(:guardrails, :warnings) || []
    )
    @logged_guardrail_passed = architecture.guardrail_passed

    redirect_to root_path(selected_id: architecture.id),
                notice: "「#{architecture.name}」を生成してDBに保存しました！"
  rescue CfnGeneratorClient::ApiError, ActiveRecord::RecordInvalid => e
    @logged_upstream_error = e.message
    Rails.logger.error("Architecture creation failed: #{e.message}")
    redirect_to root_path, alert: e.message
  end

  # DELETE /architectures/:id
  def destroy
    architecture = Architecture.find(params[:id])
    architecture.destroy!
    redirect_to root_path, notice: "履歴「#{architecture.name}」を削除しました。", status: :see_other
  end
end
