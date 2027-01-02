# カテゴリ 05 深掘り解説：コード品質＆自動テスト（RuboCop と RSpec）

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**コード規約検査（RuboCop）**」と「**自動テスト（RSpec）**」の2つを単体で深く理解するための専門解説ノートである。導入時に実行したコマンド・自動整形・`json 3.x` エラー解決の実ログは [Phase 2 実践・実験再現ログ](../experiments/phase2_ci_cd_and_devsecops_experiments.md) と紐づいている。

---

## 1. RuboCop と RSpec の決定的な違い

まずはよく混同しやすいこの2つの違いをハッキリ押さえよう。

* **RuboCop（静的解析リンター）**：アプリを**一切動かさず**、ソースコードという「文章」を読んで、書き方のルール違反や読みにくい箇所を指摘する（国語の校正係）。
* **RSpec（動的自動テスト）**：アプリを**テストモードで実際に動かし**、入力に対する出力や DB の変化が期待通りかを検証する（製品の動作試験官）。

---

## 2. RuboCop（`rubocop-rails-omakase`）の完全解説

### 2.1 何のために使うの？（Why）
コードは「書く時間」よりも「あとから読む時間」の方が圧倒的に長い。インデントやスペースの入れ方、配列の書き方がファイルごとにバラバラだと脳が疲れるし、Pull Request で人間が「ここのスペース直して」と指摘し合うのは時間の無駄だ。それを機械に1秒で自動チェック＆自動整形させるために使う。

### 2.2 どこで設定しているの？（Where）
1. `studio-web/Gemfile` ＆ `cfn-generator/Gemfile`：
   `gem "rubocop-rails-omakase", require: false`
   （Rails 8 以降で公式標準となった、Rails 開発者 DHH 氏監修の「細かすぎて息苦しくならない、実用的おまかせルールセット」！）
2. `studio-web/.rubocop.yml` ＆ `cfn-generator/.rubocop.yml`：
   ```yaml
   inherit_gem:
     rubocop-rails-omakase: rubocop.yml
   ```
   RuboCop は起動するとまずカレントディレクトリの `.rubocop.yml` を探しに行く。ここに `inherit_gem` と書いてあるため、Gem 内部にある公式ルールファイルを読み込んで適用する。

### 2.3 どのファイルを参照して、何をチェックしているの？（What & How）
`bundle exec rubocop` を実行すると、フォルダ内のすべての Ruby 関連ファイル（`studio-web` は 33ファイル、`cfn-generator` は 24ファイル）を走査する。
* **対象ファイル**：`Gemfile`, `Rakefile`, `config.ru`, `app/**/*.rb`, `config/**/*.rb`, `db/**/*.rb`, `spec/**/*.rb`
* **チェックの仕組み**：コードを文字列として見るだけでなく、Ruby の構文解析器（Parser）で「ここは配列リテラル」「ここはメソッド呼び出し」と文法構造（AST: 抽象構文木）に分解してから各ルール（Cop＝警察官と呼ばれる検査項目）でチェックする。

### 2.4 このプロジェクトで実際に検知・自動修正したルール実例
Phase 2 で初回実行したとき、以下のルール（Cop）が反応し、`bundle exec rubocop -a` で自動修正された：

| ルール名（Cop） | 修正前（違反） | 修正後（合格） | ルールの意図 |
| :--- | :--- | :--- | :--- |
| `Layout/SpaceInsideArrayLiteralBrackets` | `[{ "Key" => "Name" }]` | `[ { "Key" => "Name" } ]` | 配列とハッシュの括弧が連続するとき、スペースを入れて視認性を高める（Omakase 特徴ルール） |
| `Style/PercentLiteralDelimiters` | `%w(assets tasks)` | `%w[assets tasks]` | 配列を作る `%w` 記法は、配列らしく角括弧 `[ ]` に統一する |
| `Layout/TrailingEmptyLines` | ファイル末尾に空行が2行 | 末尾の改行は1つだけ | Git の差分（diff）が汚れる無駄な末尾空行をなくす |

* **覚えておくと便利なコマンド**：
  * `bundle exec rubocop`：検査のみ行う（CI の `.github/workflows/ci.yml` ではこれを使う。違反が1つでもあれば終了コード `1` で CI を赤く止める）。
  * `bundle exec rubocop -a`：意味が絶対に変わらない安全な違反（スペースや空行など）を自動で書き換えて直してくれる。

---

## 3. RSpec（`rspec-rails`）の完全解説

### 3.1 何のために使うの？（Why）
「機能を追加したり Gem をアップデートしたとき、既存の機能が壊れていないか（デグレしていないか）」を機械的に証明するためだ。CI パイプラインの心臓部であり、RSpec が充実しているほど安心して大胆な改修（Phase 5 の本格 UI 改修など）ができるようになる。

### 3.2 どこで設定しているの？（Where）
各サービス（`studio-web` と `cfn-generator`）の中に3つの設定ファイルがある：
1. `.rspec`：`--require spec_helper` など、毎回自動で付けるオプションを書いたファイル。
2. `spec/spec_helper.rb`：RSpec 本体（Ruby 全般向け）の基本設定ファイル。
3. `spec/rails_helper.rb`：`ENV["RAILS_ENV"] ||= "test"` を設定して Rails アプリ本体をテストモードで読み込み、`use_transactional_fixtures = true`（**1つのテストが終わるたびにテスト DB への書き込みを自動でロールバックして白紙に戻す魔法の設定**）を有効化しているファイル。

### 3.3 どのファイルを参照して、どうチェックしているの？（What & How）
`bundle exec rspec` を実行すると、`spec/` ディレクトリ配下の `*_spec.rb` をすべて実行する。テストコードの基本構造は英語の文章のように読めるのが特徴だ：

```ruby
RSpec.describe "テスト対象の名前" do
  it "期待する振る舞いの説明（〜であること）" do
    # 1. 準備 (Arrange) ：テスト用の入力データを用意する
    # 2. 実行 (Act)     ：メソッドや URL を呼び出す
    # 3. 検証 (Assert)  ：expect(実際の結果).to eq(期待値) で合否判定する！
  end
end
```

#### ① モデルスペック（部品単体のテスト）
* **ファイル**：`studio-web/spec/models/architecture_spec.rb`
* **参照先**：`studio-web/app/models/architecture.rb`
* **チェック内容**：`Architecture.new(...)` でオブジェクトを作り、`name` と `cfn_yaml` が揃っていれば `be_valid`（保存可能）になること、`canvas_data` の中身に応じて `vpc_enabled?` が `true` / `false` を正しく判定できることを検証している。

#### ② リクエストスペック（URL から出口までの一貫テスト）
コントローラー・ルーティング・モデル・（`studio-web` なら View や DB まで！）を一気通貫で動かす実戦的なテストだ。
* **`cfn-generator/spec/requests/api/v1/templates_spec.rb`**：
  `post "/api/v1/generate", params: payload, as: :json` で実際に API エンドポイントを叩き、返ってきた JSON のステータスコード（200 OK）、ガードレール合否（`passed: true/false`）、生成された CFn YAML 文字列の中身（`Type: AWS::EC2::VPC` や `AWS::SNS::Subscription` が含まれるか）を厳密に検査している。
* **`studio-web/spec/requests/architectures_spec.rb`**：
  * `get root_path` でトップ画面がエラーなく描画されるか検査。
  * `post architectures_path` で `Architecture.count`（PostgreSQL 上の件数）が `+1` 増えることを検査。

### 3.4 超重要テクニック「モック（Mock / Stub）」とは？
`studio-web/spec/requests/architectures_spec.rb` の中にこんな記述がある：

```ruby
allow(CfnGeneratorClient).to receive(:generate).and_return({
  cfn_yaml: "AWSTemplateFormatVersion: '2010-09-09'\nResources: {}",
  guardrails: { passed: true, warnings: [] }
}.with_indifferent_access)
```

* **なぜこんなことをしているの？**
  本来 `POST /architectures` を動かすと、`CfnGeneratorClient.generate` がネットワーク越しに別コンテナ `http://cfn-generator:3001` を呼び出しに行く。しかし CI（GitHub Actions）の `ci-studio-web` ジョブでは `studio-web` と `postgres` しか起動していない。
  そこで「このテストの間だけは、本物の HTTP 通信をする代わりに、この擬似データ（モック）が返ってきたことにして `studio-web` 自身の DB 保存ロジックをテストするよ！」と差し替えているのだ。
  これにより、外部サービスの起動状態やネットワーク遅延に左右されない、超高速で安定した単体テストが実現できている！
