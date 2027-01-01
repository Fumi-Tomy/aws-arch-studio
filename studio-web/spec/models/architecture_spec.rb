require "rails_helper"

RSpec.describe Architecture, type: :model do
  it "name と cfn_yaml があれば有効であること" do
    arch = Architecture.new(
      name: "Sample Arch",
      cfn_yaml: "AWSTemplateFormatVersion: '2010-09-09'",
      canvas_data: { vpc: { enabled: true }, resources: [] }
    )
    expect(arch).to be_valid
  end

  it "canvas_data の設定に応じて vpc_enabled? を正しく判定できること" do
    vpc_arch = Architecture.new(canvas_data: { vpc: { enabled: true } })
    serverless_arch = Architecture.new(canvas_data: { vpc: { enabled: false }, resources: [ { type: "sns" } ] })

    expect(vpc_arch.vpc_enabled?).to be(true)
    expect(serverless_arch.vpc_enabled?).to be(false)
  end
end
