# カテゴリ 03 深掘り解説：Ruby on Rails 7.1（MVC・2モード連携）と Bundler

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**Webアプリ・ライブラリ管理**」カテゴリを単体で深く理解するための専門解説ノートである。

---

## 1. なぜ Rails を2つのモード（フルスタック vs APIモード）で使っているの？

AWS Architecture Studio では、あえて性質の異なる2つの Rails アプリを組み合わせて動かしている。

| サービス名 | Rails のモード | 持っている機能 | 持っていない機能 | 役割 |
| :--- | :--- | :--- | :--- | :--- |
| **`studio-web`** | フルスタックモード | HTML描画（ERB）、CSS/JS配信、Cookie/CSRF保護、ActiveRecord（PostgreSQL接続） | CFn テンプレート生成ロジック | ユーザーが触る画面表示と、設計データの DB 保存 |
| **`cfn-generator`** | **API モード**（`rails new --api`） | 高速な JSON 送受信、ルーティング、モデルロジック | HTML/CSS機能、ブラウザセッション、DB接続（ステートレス） | 構成 JSON を受け取り、ガードレール診断と CFn YAML 生成を行って JSON で返す計算エンジン |

### ステートレス API（`cfn-generator`）を分けるメリット
`cfn-generator` は自分の中にデータ（状態＝State）を一切持たない。だから Phase 3 の Kubernetes 上でアクセスが増えたときに、同じコンテナを3台・5台と瞬時にコピーして並列処理（スケールアウト）するのが非常に簡単なのだ。

---

## 2. コードで追う Rails の MVC（Model - View - Controller）完全マップ

Rails は役割ごとにファイルを置く場所が厳格に決まっている（「設定より規約：Convention over Configuration」）。実際のファイルを開きながら追いかけられるよう、全主要ファイルの対応表をまとめよう。

### 2.1 `studio-web`（画面 ＆ DB 側）のファイル地図

1. **入口：`studio-web/config/routes.rb`**
   * `root "architectures#index"` → `http://localhost:3000/` にアクセスが来たら `ArchitecturesController` の `index` メソッドへ案内する。
   * `resources :architectures, only: %i[index create destroy]` → RESTful な標準 URL（`GET /architectures`, `POST /architectures`, `DELETE /architectures/:id`）を自動生成する。
   * `get "up" => "rails/health#show"` → コンテナや Kubernetes が「アプリ生きてる？」と確認する死活監視用 URL（生きていれば緑色の HTML と HTTP 200 を返す）。

2. **司令塔：`studio-web/app/controllers/architectures_controller.rb`**
   * `index`：プリセット一覧（`@presets`）と DB に保存された履歴一覧（`@architectures`）を取り出して View に渡す。`@` が付いた変数（インスタンス変数）だけが View（ERB）から参照できるルールだ。
   * `create`：画面で選ばれた `preset_key` を受け取り、`CfnGeneratorClient.generate(...)` で隣のコンテナを呼び出し、返ってきた CFn YAML と診断結果を `Architecture.create!(...)` で DB に保存してトップ画面へリダイレクトする。
   * `destroy`：指定された ID の履歴を DB から削除する。

3. **モデル①（DB担当）：`studio-web/app/models/architecture.rb`**
   * `ApplicationRecord` を継承しているため、自動的に PostgreSQL の `architectures` テーブルと繋がる。
   * `validates :name, presence: true` などのバリデーション（空っぽデータの保存拒否）や、3種類のプリセット定義（`PRESETS`）、JSON データの取り出し補助メソッドを持つ。

4. **モデル②（API通信担当）：`studio-web/app/models/cfn_generator_client.rb`**
   * DB テーブルとは繋がらない純粋な Ruby クラス（PORO）。
   * 環境変数 `CFN_GENERATOR_URL`（デフォルト `http://cfn-generator:3001`）を読み取り、Ruby 標準の `Net::HTTP` で `/api/v1/generate` に JSON を POST する。相手コンテナが落ちているときに画面が永遠に固まらないよう、`open_timeout = 3` 秒・`read_timeout = 5` 秒を設定し、失敗時は専用の `ApiError` に変換してコントローラーが安全にエラーメッセージを表示できるようにしている。

5. **画面：`studio-web/app/views/architectures/index.html.erb` ＆ `app/assets/stylesheets/studio.css`**
   * `<% ... %>`（Ruby の制御構文を実行）と `<%= ... %>`（結果の文字を HTML に出力、自動で XSS 無害化エスケープされる！）を使って、AWS 構成キャンバスやガードレール結果バッジ、生成された CloudFormation YAML を描画する。

---

### 2.2 `cfn-generator`（API ＆ 診断エンジン側）のファイル地図

1. **入口：`cfn-generator/config/routes.rb`**
   * `namespace :api do namespace :v1 do post "generate", to: "templates#generate"`
   * URL に `/api/v1/` とバージョン番号を入れておくことで、将来仕様が大きく変わる `/api/v2/` を作るときも古い呼び出し元を壊さずに共存できる。

2. **司令塔：`cfn-generator/app/controllers/api/v1/templates_controller.rb`**
   * **Strong Parameters（`architecture_params` メソッド）**：
     `params.require(:architecture).permit(:name, :description, canvas_data: ...)`
     外から送られてきた JSON のうち、明示的に許可（`permit`）したキーだけを通す検問所。想定外の悪意あるパラメータを送り込まれる攻撃（Mass Assignment）を防いでいる（Brakeman もここが正しく書かれているかチェックしている！）。
   * `render json: result, status: :ok`：HTML ではなく JSON 文字列としてレスポンスを返す。

3. **頭脳：`cfn-generator/app/models/cfn_builder.rb`**
   * `check_guardrails`：リソース配列を走査し、`type == "rds"` かつ `subnet == "public"` のリソースがあれば「RDS が Public Subnet に配置されています」という PFE ガードレール警告を生成する。
   * `vpc_needed?`：EC2 や RDS が含まれる構成では VPC と Public/Private Subnet を自動生成し、SNS + SQS のようなフルマネージド（VPC レス）構成では余計な VPC を出さない賢い判定を行う。
   * `build_template_hash` → `YAML.dump`：Ruby のハッシュ構造で CloudFormation テンプレート（`AWSTemplateFormatVersion`, `Description`, `Resources`）を組み立て、最後に綺麗な YAML 形式へ変換する。

---

## 3. 環境別設定（`development` / `test` / `production`）の仕組み

Rails は環境変数 `RAILS_ENV` の値によって、読み込む設定ファイルを自動で切り替える。

* `config/environments/development.rb`（ローカル開発用）：コードを書き換えたらサーバー再起動なしで即リロードする、エラー時は詳しい原因画面を出す。
* `config/environments/test.rb`（RSpec 自動テスト用）：テストが高速に回るようキャッシュ等を調整。
* `config/environments/production.rb`（本番コンテナ・K8s 用）：
  Phase 2 でここを2箇所カスタマイズした！
  1. `config.force_ssl = ENV["RAILS_FORCE_SSL"] == "true"`：デフォルトだと Rails 本番環境はすべての HTTP 通信を HTTPS へ強制リダイレクト（301）してしまう。次の Phase 3 でローカル Kubernetes クラスタ内部で `http://cfn-generator:3001` と HTTP 通信できるように環境変数スイッチ式に変更した。
  2. `config.public_file_server.enabled = ENV["RAILS_SERVE_STATIC_FILES"] != "false"`：前段に NGINX を置かなくても、Rails（Puma）自身が事前コンパイル済みの CSS/JS（`public/assets/`）を配信できるようにした。

---

## 4. Bundler（`Gemfile` と `Gemfile.lock`）の深掘り

### 4.1 バージョン指定記号 `~>` の意味を知ろう！
`Gemfile` に出てくる `gem "rails", "~> 7.1.6"` や `gem "json", "~> 2.7"` の `~>`（悲観的バージョン指定）は超頻出ルールだ：
* `~> 7.1.6` ＝ **`7.1.6` 以上、`7.2.0` 未満**（つまり `7.1.7` などのバグ修正パッチは OK だけど、`7.2` には勝手に上げない）。
* `~> 2.7` ＝ **`2.7` 以上、`3.0` 未満**（つまり `2.21.2` は OK だけど、互換性が壊れるメジャーアップデート `3.0` には絶対に上げない）。

Phase 2 で RuboCop を追加したとき、`json` Gem に制約がなかったせいで `3.3.2` が入って Rails 7.1 の `quirks_mode` 引数がエラーになったのを、`gem "json", "~> 2.7"` の1行で見事に解決できたのはこの仕組みのおかげだ！

### 4.2 `group :development, :test` と `require: false` の意味
```ruby
group :development, :test do
  gem "rspec-rails", "~> 6.1"
  gem "rubocop-rails-omakase", require: false
  gem "brakeman", require: false
end
```
* **`group :development, :test`**：開発とテストのときだけ使う印。本番 `Dockerfile` で `BUNDLE_WITHOUT="development:test"` を指定すると、このブロック内の Gem は本番コンテナに一切インストールされない。
* **`require: false`**：Rails は起動時に `Gemfile` に書かれた Gem を自動でメモリに読み込もうとする。しかし `rubocop` や `brakeman` はコマンドラインから単体で実行する検査ツールであり、Web サーバー（Puma）の中に読み込む必要はないため、`require: false` を付けて Rails の起動速度とメモリ消費を守っている。
