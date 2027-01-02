require "json"
require "logger"
require "socket"

# 標準出力（STDOUT）に出す全ログを純粋な1行JSONに統一するフォーマッタ
# - Lograge が生成した JSON 文字列はプレフィックスを付けずそのまま1行で出力
# - Rails.logger.info / error 等の一般ログも共通キーを持つ JSON に包んで出力
class JsonLogFormatter < ::Logger::Formatter
  def initialize(service_name:)
    super()
    @service_name = service_name
    @hostname = Socket.gethostname
  end

  def call(severity, time, _progname, msg)
    text = msg.to_s.strip
    return "" if text.empty?

    if json_object?(text)
      "#{text}\n"
    else
      payload = {
        timestamp: time.utc.iso8601(3),
        level: severity,
        service: @service_name,
        host: @hostname,
        request_id: current_request_id,
        message: text
      }.compact
      "#{JSON.generate(payload)}\n"
    end
  end

  private

  def current_request_id
    return nil unless defined?(Current) && Current.respond_to?(:request_id)

    Current.request_id
  end

  def json_object?(text)
    return false unless text.start_with?("{") && text.end_with?("}")

    JSON.parse(text)
    true
  rescue JSON::ParserError
    false
  end
end
