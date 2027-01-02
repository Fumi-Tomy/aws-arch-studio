# Phase 4 障害対応訓練（Chaos Engineering）用の疑似障害注入クラス
# - 通常の本番稼働時は delay_ms=0, error_rate=0 で完全に無害
# - CHAOS_ENABLED=true の環境（ローカルK8s検証）または環境変数指定時に、
#   任意のレイテンシ遅延（最大5000ms）や HTTP 500 エラー率（0〜100%）を動的に注入できる
class ChaosInjector
  class SimulatedFailureError < StandardError; end

  MAX_DELAY_MS = 5000
  MUTEX = Mutex.new

  class << self
    def enabled?
      ENV["CHAOS_ENABLED"] == "true"
    end

    def current_config
      MUTEX.synchronize do
        ensure_initialized!
        {
          chaos_enabled: enabled?,
          delay_ms: @delay_ms,
          error_rate: @error_rate
        }
      end
    end

    def configure!(delay_ms: nil, error_rate: nil)
      MUTEX.synchronize do
        ensure_initialized!
        @delay_ms = clamp_delay(delay_ms) unless delay_ms.nil?
        @error_rate = clamp_rate(error_rate) unless error_rate.nil?
        {
          chaos_enabled: enabled?,
          delay_ms: @delay_ms,
          error_rate: @error_rate
        }
      end
    end

    def reset!
      MUTEX.synchronize do
        @delay_ms = clamp_delay(ENV.fetch("CFN_FAULT_DELAY_MS", "0"))
        @error_rate = clamp_rate(ENV.fetch("CFN_FAULT_ERROR_RATE", "0"))
      end
    end

    # リクエスト処理前に呼び出し、注入された障害種別（なければ nil）を返す
    # エラー注入時は SimulatedFailureError を送出する
    def apply!(random_number: rand(100))
      config = current_config
      injected = []

      if config[:delay_ms].positive?
        sleep(config[:delay_ms] / 1000.0)
        AppMetrics.record_fault_injection(fault_type: "delay")
        injected << "delay_#{config[:delay_ms]}ms"
      end

      if config[:error_rate].positive? && random_number < config[:error_rate]
        AppMetrics.record_fault_injection(fault_type: "error")
        raise SimulatedFailureError,
              "Simulated internal template engine failure (error_rate=#{config[:error_rate]}%)"
      end

      injected.empty? ? nil : injected.join(",")
    end

    private

    def ensure_initialized!
      return if defined?(@delay_ms) && !@delay_ms.nil?

      @delay_ms = clamp_delay(ENV.fetch("CFN_FAULT_DELAY_MS", "0"))
      @error_rate = clamp_rate(ENV.fetch("CFN_FAULT_ERROR_RATE", "0"))
    end

    def clamp_delay(value)
      value.to_i.clamp(0, MAX_DELAY_MS)
    end

    def clamp_rate(value)
      value.to_i.clamp(0, 100)
    end
  end
end
