require "rails_helper"

RSpec.describe "Architectures", type: :request do
  describe "GET /" do
    it "トップ画面（AWS Architecture Studio）が正常に表示されること" do
      get root_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("AWS Architecture Studio")
    end
  end

  describe "POST /architectures" do
    it "cfn-generatorの結果を受け取ってPostgreSQLに保存できること" do
      # CIでの単体テストでも安定して動くよう、外部コンテナ通信をモック（擬似応答）に置き換える
      allow(CfnGeneratorClient).to receive(:generate).and_return({
        cfn_yaml: "AWSTemplateFormatVersion: '2010-09-09'\nResources: {}",
        guardrails: { passed: true, warnings: [] }
      }.with_indifferent_access)

      expect {
        post architectures_path, params: { preset_key: "sns_sqs_fanout" }
      }.to change(Architecture, :count).by(1)

      expect(response).to have_http_status(:found)
      saved = Architecture.last
      expect(saved.name).to include("SNS + SQS")
      expect(saved.guardrail_passed).to be(true)
    end
  end
end
