# リクエスト単位のコンテキスト（request_id 等）をスレッドセーフに保持するクラス
class Current < ActiveSupport::CurrentAttributes
  attribute :request_id
end
