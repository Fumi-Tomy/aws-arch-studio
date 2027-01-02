class ApplicationController < ActionController::API
  before_action :set_current_request_context

  # Lograge のイベントペイロードへリクエストIDや診断結果・疑似障害情報を受け渡す
  def append_info_to_payload(payload)
    super
    payload[:request_id] = request.request_id
    payload[:remote_ip] = request.remote_ip
    payload[:architecture_name] = @logged_architecture_name if defined?(@logged_architecture_name)
    payload[:guardrail_passed] = @logged_guardrail_passed if defined?(@logged_guardrail_passed)
    payload[:fault_injected] = @logged_fault_injected if defined?(@logged_fault_injected)
    payload[:error_message] = @logged_error_message if defined?(@logged_error_message)
  end

  private

  def set_current_request_context
    Current.request_id = request.request_id
  end
end
