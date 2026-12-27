class Architecture < ApplicationRecord
  validates :name, presence: true
  validates :cfn_yaml, presence: true

  # 定番アーキテクチャ図鑑（Golden Path ＆ ガードレール検証用プリセット）
  PRESETS = {
    "web_3tier_safe" => {
      name: "Web + RDS 基本構成 (Golden Path)",
      badge: "VPCあり / 推奨構成",
      description: "Public SubnetにWebサーバー(EC2)、Private SubnetにDB(RDS)を分離配置した王道のセキュア構成。",
      canvas_data: {
        vpc: { enabled: true, cidr: "10.0.0.0/16" },
        resources: [
          { id: "WebServerEC2", type: "ec2", subnet: "public" },
          { id: "PrimaryRDS", type: "rds", subnet: "private" }
        ]
      }
    },
    "sns_sqs_fanout" => {
      name: "SNS + SQS ファンアウト非同期構成",
      badge: "VPCレス / マネージド",
      description: "VPCを使わず、1つのSNSトピックから複数のSQSキューへイベントを同時配信する疎結合アーキテクチャ。",
      canvas_data: {
        vpc: { enabled: false },
        resources: [
          { id: "OrderTopic", type: "sns" },
          { id: "BillingQueue", type: "sqs", subscribe_to: "OrderTopic" },
          { id: "ShippingQueue", type: "sqs", subscribe_to: "OrderTopic" }
        ]
      }
    },
    "web_3tier_risky" => {
      name: "【診断テスト】RDS Public配置アンチパターン",
      badge: "ガードレール警告検証",
      description: "誤ってRDSをPublic Subnetに配置してしまったケース。PFEガードレール診断が警告を検知するか確認する。",
      canvas_data: {
        vpc: { enabled: true, cidr: "10.0.0.0/16" },
        resources: [
          { id: "WebServerEC2", type: "ec2", subnet: "public" },
          { id: "ExposedRDS", type: "rds", subnet: "public" }
        ]
      }
    }
  }.freeze

  # PostgreSQLのjsonbカラムは文字列キーで返るため、with_indifferent_access で安全に扱う
  def normalized_canvas
    (canvas_data || {}).with_indifferent_access
  end

  def vpc_enabled?
    vpc = normalized_canvas[:vpc]
    return ActiveModel::Type::Boolean.new.cast(vpc[:enabled]) if vpc && !vpc[:enabled].nil?

    resources_list.any? { |r| %w[ec2 rds].include?(r[:type].to_s.downcase) }
  end

  def vpc_cidr
    normalized_canvas.dig(:vpc, :cidr).presence || "10.0.0.0/16"
  end

  def resources_list
    Array(normalized_canvas[:resources]).map(&:with_indifferent_access)
  end

  def public_resources
    resources_list.select { |r| r[:subnet].to_s == "public" }
  end

  def private_resources
    resources_list.select { |r| r[:subnet].to_s != "public" }
  end

  def warnings_list
    Array(guardrail_warnings)
  end
end
