class ApplicationController < ActionController::Base
  before_action :set_current_request_context

  # Lograge のイベントペイロードへリクエストIDや業務コンテキストを受け渡す
  def append_info_to_payload(payload)
    super
    payload[:request_id] = request.request_id
    payload[:remote_ip] = request.remote_ip
    payload[:preset_key] = @logged_preset_key if defined?(@logged_preset_key)
    payload[:guardrail_passed] = @logged_guardrail_passed if defined?(@logged_guardrail_passed)
    payload[:upstream_error] = @logged_upstream_error if defined?(@logged_upstream_error)
  end

  private

  def set_current_request_context
    Current.request_id = request.request_id
  end
end
