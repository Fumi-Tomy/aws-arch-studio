# AWS Architecture Studio — Platform Engineering 実践学習ノートブック

このノートブックは、**AWS Architecture Studio** プロジェクトを通じて実践したすべての技術・設定ファイル・ツールについて、「**何のためにあるのか（Why）**」「**どこで設定しているのか（Where）**」「**どのファイルを参照して何を動かしているのか（What & How）**」を初歩から一つずつ理解するための専用教科書である。

> [!TIP]
> **Gemini / NotebookLM での活用方法**
> このファイル（`docs/LEARNING_NOTEBOOK.md`）を Google の **NotebookLM**（https://notebooklm.google.com/）にソースとしてアップロード（または Google ドライブ経由で連携）すると、Gemini に自分の言葉で質問して対話学習したり、「音声概要（ポッドキャスト風の掛け合い解説）」や「理解度クイズ」を自動生成して復習できる。各 Phase が完了するたびに、その Phase の技術解説をこのノートブックへ追記していく。

---

## 目次

1. [全体マップ：Phase 1〜3 で登場した全技術カタログ](#1-全体マップphase-13-で登場した全技術カタログ)
2. [Phase 1 徹底解説：コンテナ開発環境と3コンテナ連携・Railsの基礎](#2-phase-1-徹底解説コンテナ開発環境と3コンテナ連携railsの基礎)
   - 2.1 Git と `.gitattributes`（Windows と Linux の改行コード問題）
   - 2.2 Docker / `Dockerfile.dev` / `compose.yaml`（3コンテナ構成の裏側）
   - 2.3 Ruby on Rails 7.1 と MVC バトンリレー（画面から API・DB 保存までの全経路）
   - 2.4 Bundler（`Gemfile` と `Gemfile.lock` の役割）
3. [Phase 2 徹底解説：CI品質ゲート・DevSecOps・コンテナレジストリ自動化](#3-phase-2-徹底解説ci品質ゲートdevsecopsコンテナレジストリ自動化)
   - 3.1 4つの品質・セキュリティツールの役割分担（比較表）
   - 3.2 RSpec（自動テスト：アプリの動作保証ゲート）
   - 3.3 RuboCop（リンター：コード規約・読みやすさゲート）
   - 3.4 Brakeman（SAST：Rails コードのセキュリティ脆弱性ゲート）
   - 3.5 マルチステージ `Dockerfile`（開発用と本番用の決定的な違い）
   - 3.6 Trivy（コンテナイメージ＆依存ライブラリ・秘密情報のスキャン）
   - 3.7 GitHub Actions と GHCR（CI/CD パイプラインの全体設計）
4. [Phase 3 徹底解説：ローカル Kubernetes（`k3d`）と Argo CD による GitOps 宣言的運用](#4-phase-3-徹底解説ローカル-kubernetesk3dと-argo-cd-による-gitops-宣言的運用)
   - 4.1 `k3d` と 3ノード Kubernetes クラスタの裏側（`k8s/k3d-cluster.yaml`）
   - 4.2 `compose.yaml` から 8種類の K8s マニフェストへの翻訳マップ（AWS 対比）
   - 4.3 K8s 運用実験で実証した「自己修復・無停止更新・防波堤ロールバック」
   - 4.4 Kustomize と Argo CD による Pull 型 GitOps（自動同期＆ドリフト自動修復）
5. [NotebookLM / 復習用の理解度チェック質問リスト](#5-notebooklm--復習用の理解度チェック質問リスト)

---

## 1. 全体マップ：Phase 1〜3 で登場した全技術カタログ

まずは「これまで何の技術を使って、それぞれが全体の中でどのポジションを担当しているのか」を俯瞰しよう。

```mermaid
flowchart TB
    subgraph Dev["Phase 1: ローカル開発環境 (Docker Compose)"]
        Browser["ブラウザ (localhost:3000)"] --> Web["studio-web (Rails フルスタック)"]
        Web -- "SQL保存・取得" --> PG[("postgres (PostgreSQL 16)")]
        Web -- "HTTP POST /api/v1/generate" --> Gen["cfn-generator (Rails APIモード)"]
    end

    subgraph CICD["Phase 2: GitHub Actions (CI/CD & DevSecOps 品質ゲート)"]
        GitPush["Git Push / Pull Request"] --> Lint["1. RuboCop (コードの書き方検査)"]
        Lint --> SAST["2. Brakeman (Railsコードの脆弱性検査)"]
        SAST --> Test["3. RSpec (機能が正しく動くか自動テスト)"]
        Test --> Build["4. マルチステージ Docker Build (軽量本番イメージ作成)"]
        Build --> Scan["5. Trivy (OS・Gem・秘密情報のX線検査)"]
        Scan -- "mainブランチのみ" --> GHCR[("6. GHCR (コンテナ保管庫へ自動納品)")]
    end

    subgraph GitOps["Phase 3: Kubernetes (k3d) & Argo CD (宣言的 GitOps 運用)"]
        Kustomize["GitHub上の k8s/base/<br/>(Kustomize マニフェスト)"] <-- "常時監視 (Pull) &<br/>ドリフト自動修復" --- ArgoCD["Argo CD"]
        ArgoCD -- "PreSync Job (DB Migrate) -> 無停止同期" --> K8sApp["k3d 3ノード K8s クラスタ<br/>Ingress -> studio-web(2台) -> cfn-generator(2台) / postgres(PVC)"]
        GHCR -. "不変タグ :sha-xxxxxxx を取得" .-> K8sApp
    end

    Dev -. "コードをコミットしてPush" .-> GitPush
    Dev -. "マニフェスト変更をPush" .-> Kustomize
```

| カテゴリ | 技術・ツール名 | 一言でいうと何？ | このプロジェクトでの役割 |
| :--- | :--- | :--- | :--- |
| **OS差分吸収** | `.gitattributes` | 改行コードの自動翻訳ルール | Windows（CRLF）で作ったファイルを Linux コンテナ用（LF）に統一する |
| **コンテナ基盤** | Docker / Docker Compose | 軽量な仮想実行箱と一括起動ツール | `studio-web`・`cfn-generator`・`postgres` の3つをコマンド1発で立ち上げる |
| **Webアプリ** | Ruby on Rails 7.1 | Ruby 製の定番 Web フレームワーク | 画面表示とDB管理（`studio-web`）、CFn生成API（`cfn-generator`）の2役で活躍 |
| **データベース** | PostgreSQL 16 | オープンソースのリレーショナルDB | 作成したアーキテクチャ構成（JSONB形式）や生成した CFn YAML を永続保存する |
| **ライブラリ管理** | Bundler (`Gemfile`) | Ruby 部品（Gem）の取り寄せ係 | Rails や RSpec、RuboCop などのバージョンを揃えてインストールする |
| **自動テスト** | **RSpec** | 動作チェックの自動運転ロボット | 画面表示・API応答・ガードレール警告・DB保存が壊れていないか自動で確認する |
| **コード規約検査** | **RuboCop** | コードの書き方・見た目の校正係 | インデントや空白、Ruby/Rails らしい統一された書き方になっているか検査する |
| **コード脆弱性検査** | **Brakeman** | Rails 専門のセキュリティ診断医 | SQLインジェクションやXSSなど、自分が書いたコードの設計ミスを静的に見つける |
| **コンテナ検査** | **Trivy** | コンテナ丸ごとの空港保安検査場 | Linux OSパッケージや外部Gemの既知脆弱性（CVE）、秘密情報の混入を検査する |
| **CI/CD自動化** | **GitHub Actions** | テスト〜納品の自動工場ライン | GitHub への Push や PR を合図に、上記すべての検査とビルドをクラウド上で自動実行する |
| **イメージ保管庫** | **GHCR** | コンテナイメージの専用倉庫 | 検査に合格した本番用コンテナを保管し、Phase 3 の Kubernetes へ配れるようにする |
| **ローカルK8s** | **k3d / Kubernetes** | コンテナ運用の自動操縦クラスタ | Docker 上に3ノード K8s を構築し、複数 Pod の負荷分散・自己修復・無停止更新を担う |
| **K8s構成管理** | **Kustomize** | K8s マニフェストの束ね＆タグ管理係 | 9枚の YAML を束ね、デプロイする不変イメージタグ（`:sha-xxxxxxx`）を一括制御する |
| **GitOps自動同期** | **Argo CD** | Git とクラスタの一致を見張る番人 | GitHub 上のマニフェスト変更を検知してクラスタへ自動同期し、手動変更も自動修復する |

### カテゴリ別・個別深掘り解説資料（`docs/catalog/`）
各技術をより詳しく単体で学びたいときは、以下のカテゴリ別専門ノートを参照しよう（Phase が進むごとに新しいカテゴリの資料も追加していくよ）：

1. [01_Gitブランチ運用とOS差分吸収（`.gitattributes` / `.gitignore`）](./catalog/01_git_and_os_diff.md)
2. [02_Docker・マルチステージビルド・Docker Compose](./catalog/02_docker_and_containers.md)
3. [03_Ruby on Rails 7.1（MVC・2モード連携）と Bundler](./catalog/03_rails_and_bundler.md)
4. [04_PostgreSQL 16・ActiveRecord・マイグレーション運用](./catalog/04_postgresql_and_database.md)
5. [05_コード品質＆自動テスト（RuboCop と RSpec）](./catalog/05_quality_gates_rspec_rubocop.md)
6. [06_DevSecOps セキュリティ検査（Brakeman と Trivy）](./catalog/06_devsecops_brakeman_trivy.md)
7. [07_GitHub Actions（CI/CD）と GHCR（コンテナレジストリ）](./catalog/07_cicd_github_actions_ghcr.md)
8. [08_ローカル Kubernetes（`k3d`）と K8s マニフェスト設計](./catalog/08_kubernetes_and_k3d.md)
9. [09_Kustomize と Argo CD による Pull 型 GitOps](./catalog/09_gitops_argocd_kustomize.md)

### Phase 別・操作＆実験再現ログ（`docs/experiments/`）
「実際にどのファイルを用意・編集し、どんなコマンドを叩いて、どんな出力ログと変化が起きたのか」を手元で再現・追体験するための詳細実験記録はこちら：

* **Phase 2 実験記録**：[Phase 2 実践・実験再現ログ：CI/CD パイプライン構築・マルチステージビルド・DevSecOps スキャン](./experiments/phase2_ci_cd_and_devsecops_experiments.md)
* **Phase 3 実験記録**：[Phase 3 実践・実験再現ログ：ローカル Kubernetes（`k3d`）構築・運用実験・Argo CD GitOps](./experiments/phase3_k8s_and_gitops_experiments.md)

---

## 2. Phase 1 徹底解説：コンテナ開発環境と3コンテナ連携・Railsの基礎

Platform Engineering の第一歩は「誰がクローンしても、コマンド1つで迷わず同じ開発環境が立ち上がること（Developer Experience の土台）」だったね。Phase 1 で作った土台の仕組みをファイル単位で紐解いていこう。

### 2.1 Git と `.gitattributes`（Windows と Linux の改行コード問題）

* **何のため？**
  Windows のテキストエディタは改行を `CRLF`（`\r\n`）で保存することが多いけれど、Docker コンテナの中身は Linux（Debian）なので改行を `LF`（`\n`）として解釈する。もし `bin/rails` などの起動スクリプトに `CRLF` が混ざると、Linux コンテナ内で「そんなファイルやコマンドは存在しない！」という謎の起動エラーが起きてしまう。
* **どこで設定し、何をしている？**
  リポジトリ直下の `.gitattributes` で設定している。
  * `* text=auto eol=lf`：すべてのテキストファイルの改行コードを強制的に Linux 標準の `LF` に揃える。
  * `*.bat`, `*.cmd`, `*.ps1`：Windows 専用スクリプトだけは `CRLF` を維持する。
* **Phase 2 の GitHub Actions で見つかった「もう1つの OS 差分（実行権限 `+x`）」**：
  Windows 上でコミットした `bin/rails` や `bin/docker-entrypoint` は、Git 上のファイル権限が `100644`（実行権限なし）になりやすく、本物の Linux（GitHub Actions の `ubuntu-latest`）で動かした瞬間に `bin/rails: Permission denied` が発生した。そこで `git update-index --chmod=+x` を使って全 `bin/*` スクリプトを `100755`（実行可能）として Git に記録し直したことで、CI でも本番コンテナ起動でも確実に動くようになった！

---

### 2.2 Docker / `Dockerfile.dev` / `compose.yaml`（3コンテナ構成の裏側）

#### ① なぜ1つのコンテナに全部入れず、3コンテナに分けたの？
実務のクラウドネイティブ開発（マイクロサービス）では、「画面とユーザーデータを扱う Web 層」と「重い計算やテンプレート変換を行うステートレスな API 層」と「データベース層」を分離するのが定番だからだ。分けることで、コンテナ間のネットワーク通信・独立したデプロイ・どこでエラーが起きたかの障害切り分け（Phase 3〜4 のテーマ！）を本物そっくりに体験できる。

#### ② `Dockerfile.dev` は何をしているファイル？
「1台分の開発用コンテナ（箱）の組み立て説明書」だよ。
* **参照場所**：`studio-web/Dockerfile.dev` と `cfn-generator/Dockerfile.dev`
* **上から順にやっていること**：
  1. `FROM ruby:3.3-slim`：Debian Linux に Ruby 3.3 だけが入った公式の軽量ベースイメージを持ってくる。
  2. `RUN apt-get install ...`：Ruby の部品（Gem）の中には C 言語で書かれた高速部品（YAML 解析の `psych` や PostgreSQL 通信の `pg`）があるため、それを組み立てる工具（`build-essential`, `libyaml-dev`, `libpq-dev`）とヘルスチェック用の `curl` を Linux にインストールする。（※DB を使わない `cfn-generator` には `libpq-dev` すら入れていない！）
  3. `WORKDIR /app`：コンテナ内の作業部屋を `/app` に決める。
  4. `COPY Gemfile Gemfile.lock ./` → `RUN bundle install`：**ここがプロの工夫！** アプリのコードをコピーするより先に `Gemfile` だけをコピーしてライブラリを入れている。Docker は「前の行から変更がないステップはキャッシュ（前回の結果）を使い回す」性質があるため、普段 `app/` のコードを書き換えただけでは重い `bundle install` がやり直しにならず、数秒でビルドが終わる。
  5. `COPY . .`：残りのアプリコード一式を `/app` にコピーする。
  6. `CMD [...]`：コンテナ起動時に Rails サーバー（`studio-web` は 3000番、`cfn-generator` は 3001番）を立ち上げる。`-b 0.0.0.0` を付けることで、コンテナの外（Windows のブラウザや隣のコンテナ）からの通信を受け付けるようになる。

#### ③ `compose.yaml` は何をしているファイル？
「3つのコンテナを同じ仮想ネットワークで繋ぎ、正しい順番で一括起動する指揮者（オーケストレーター）」だよ。
* **参照場所**：リポジトリ直下の `compose.yaml`
* **重要な4つの仕掛け**：
  1. **仮想ネットワークと名前解決**：`compose.yaml` に書いたサービス名（`postgres`, `cfn-generator`, `studio-web`）がそのまま**ホスト名（ドメイン名）**になる。だから `studio-web` の中から `http://cfn-generator:3001` や `DB_HOST: postgres` と書くだけで隣のコンテナに通信が届く！
  2. **2種類の `volumes`（データの置き場）**：
     * `postgres_data:/var/lib/postgresql/data`（名前付きボリューム）：コンテナを停止・削除しても DB のデータが消えないように Docker 管理領域へ永続化する。
     * `./studio-web:/app`（バインドマウント）：Windows 側のフォルダをコンテナ内の `/app` とリアルタイム同期する。Windows のエディタでコードを書き換えた瞬間に、コンテナ再ビルドなしで画面に反映される開発用の魔法！
  3. **`healthcheck` と `depends_on`（起動順の制御）**：
     「PostgreSQL のコンテナが起動した瞬間」はまだ DB の準備中で接続できないことがある。そこで `pg_isready -U postgres` コマンドで「本当に SQL を受け付けられる状態（`service_healthy`）になったか」を確認してから `studio-web` を起動し、起動時に `bin/rails db:prepare`（DB がなければ作成＋テーブル作成）を自動実行している。

---

### 2.3 Ruby on Rails 7.1 と MVC バトンリレー（画面から API・DB 保存までの全経路）

Rails の基本である **MVC（Model - View - Controller）** が、このアプリで実際にどのファイルをどう通って動いているのか、ブラウザで「プリセットから生成」ボタンを押したときのバトンリレーを追いかけてみよう！

```mermaid
sequenceDiagram
    actor User as ブラウザ
    participant SW_Route as studio-web<br/>config/routes.rb
    participant SW_Ctrl as ArchitecturesController<br/>(Controller)
    participant Client as CfnGeneratorClient<br/>(HTTP通信モデル)
    participant CG_Ctrl as cfn-generator<br/>TemplatesController
    participant Builder as CfnBuilder<br/>(CFn生成・診断モデル)
    participant Model as Architecture<br/>(ActiveRecord Model)
    participant DB as PostgreSQL
    participant View as index.html.erb<br/>(View)

    User->>SW_Route: POST /architectures (preset_key送信)
    SW_Route->>SW_Ctrl: create アクション呼び出し
    SW_Ctrl->>Client: CfnGeneratorClient.generate(...)
    Client->>CG_Ctrl: HTTP POST http://cfn-generator:3001/api/v1/generate (JSON)
    CG_Ctrl->>Builder: CfnBuilder.new(params).call
    Builder-->>CG_Ctrl: { cfn_yaml, guardrails: { passed, warnings } }
    CG_Ctrl-->>Client: HTTP 200 OK (JSON応答)
    Client-->>SW_Ctrl: 解析済み結果ハッシュ
    SW_Ctrl->>Model: Architecture.create!(...)
    Model->>DB: INSERT INTO architectures ...
    SW_Ctrl-->>User: トップ画面 (GET /) へリダイレクト
    User->>SW_Ctrl: GET /
    SW_Ctrl->>Model: Architecture.order(created_at: :desc)
    Model->>DB: SELECT * FROM architectures ...
    SW_Ctrl->>View: @presets, @architectures を渡してHTML描画
    View-->>User: キャンバス図解・診断結果・CFn YAMLを表示！
```

各ファイルの役割を1つずつ確認しよう：

1. **ルーティング（案内係）**：
   * `studio-web/config/routes.rb`：「`GET /` が来たら `ArchitecturesController#index` へ」「`POST /architectures` が来たら `#create` へ」「`GET /up` は死活監視用ヘルスチェックへ」と URL と処理先を紐づけている。
   * `cfn-generator/config/routes.rb`：`namespace :api` → `namespace :v1` で `/api/v1/generate` という実務定番のバージョン付き API URL を作っている。
2. **コントローラー（交通整理係）**：
   * `studio-web/app/controllers/architectures_controller.rb`：画面からのリクエストを受け取り、モデル（`CfnGeneratorClient` と `Architecture`）に仕事を頼んで、最後に画面（View またはリダイレクト）へ繋ぐ。自分では複雑な計算や SQL を書かないのが MVC の鉄則！
   * `cfn-generator/app/controllers/api/v1/templates_controller.rb`：送られてきた JSON から許可した項目だけを受け取る **Strong Parameters（`params.require(:architecture).permit(...)`）** で不正データの混入を防ぎ、`CfnBuilder` を呼び出して結果を JSON で返す。
3. **モデル（ビジネスロジック ＆ DB 担当）**：
   * **DB と繋がるモデル（ActiveRecord）**：`studio-web/app/models/architecture.rb`
     `ApplicationRecord` を継承しており、`db/migrate/..._create_architectures.rb`（マイグレーション設計図）から作られた PostgreSQL の `architectures` テーブル（`db/schema.rb` に現在のテーブル構造が記録される）と自動で読み書きする。接続先のホスト名やパスワードは `studio-web/config/database.yml` が環境変数（`DB_HOST` など）から読み取っている。
   * **DB を持たない純粋なロジックモデル（PORO: Plain Old Ruby Object）**：
     * `studio-web/app/models/cfn_generator_client.rb`：Ruby 標準の `Net::HTTP` で `CFN_GENERATOR_URL`（`http://cfn-generator:3001`）へ JSON を POST する通信専門クラス。3〜5秒のタイムアウトを設けて、相手が落ちていても無限待ちにならないようにしている。
     * `cfn-generator/app/models/cfn_builder.rb`：このアプリの頭脳！受け取った構成データを見て、① **ガードレール診断**（例：`type == "rds"` なのに `subnet == "public"` だったらセキュリティ警告を追加！）を行い、② VPC が必要な構成かどうかを判定して CloudFormation の Hash を組み立て、`YAML.dump` で正しい CFn YAML 文字列に変換している。
4. **ビュー（画面の見た目担当）**：
   * `studio-web/app/views/architectures/index.html.erb` と `app/assets/stylesheets/studio.css`：コントローラーから渡された `@selected_architecture` などのデータを使って、HTML（ERB テンプレート）と CSS Grid で AWS 構成キャンバス・診断バッジ・CFn コードを描画している。

---

### 2.4 Bundler（`Gemfile` と `Gemfile.lock` の役割）

* **`Gemfile`（注文書）**：「Rails は 7.1 系の最新（`~> 7.1.6`）がほしい」「RSpec は開発・テスト環境（`group :development, :test`）にだけ入れてほしい」という**人間が書く希望リスト**。
* **`Gemfile.lock`（確定納品書）**：`bundle install` を実行したときに、Rails が裏で必要とする約 100 個の孫ライブラリまで含めて「実際にインストールした正確なバージョン番号すべて」を自動記録したファイル。
* **なぜ両方必要なの？**
  `Gemfile.lock` を Git で共有しているおかげで、ローカル PC でも、半年後の別の PC でも、GitHub Actions のサーバー上でも、本番コンテナの中でも **1ミリも狂わず全く同じバージョンの Gem 群** が再現される！

---

## 3. Phase 2 徹底解説：CI品質ゲート・DevSecOps・コンテナレジストリ自動化

> [!NOTE]
> **Phase 2 の全コマンド操作・ファイル編集・トラブルシュート再現ログ**
> 裏側で実際にどのファイルを作成・編集し、どのコマンドを実行してエラー（`EOLRails` / `json 3.x quirks_mode` / `debug-1.9.2 CRITICAL CVE` / `bin/rails: Permission denied`）を解決したかの完全な時系列ログは **[Phase 2 実践・実験再現ログ](./experiments/phase2_ci_cd_and_devsecops_experiments.md)** に収録している。

Phase 2 のテーマは「**人間が気をつけなくても、危ないコードや壊れたアプリが絶対に本番へ混入しない自動品質ゲート（DevSecOps パイプライン）を作ること**」だよ。

### 3.1 4つの品質・セキュリティツールの役割分担（比較表）

「RuboCop も Brakeman も RSpec も Trivy も、全部チェックツールでしょ？何が違うの？」という疑問を、家の建築に例えて整理しよう！

| ツール名 | 分類 | 家づくりでの例え | アプリを動かす？ | 何を見張っている？ |
| :--- | :--- | :--- | :--- | :--- |
| **RuboCop** | Linter（コード規約検査） | 図面の書き方・寸法表記の統一チェック | 動かさない（静的） | インデント・スペース・括弧など、**コードの読みやすさと統一ルール** |
| **Brakeman** | SAST（静的セキュリティ解析） | 設計図上の防犯チェック（鍵のない窓がないか） | 動かさない（静的） | **自分たちが書いた Rails コード** に SQLインジェクションや XSS の穴がないか |
| **RSpec** | 自動テスト（単体・APIテスト） | 実際に水道や電気を通して動くか試運転 | **実際に動かす（動的）** | API を叩いたり DB に保存して、**アプリの仕様通りに正しく動作するか** |
| **Trivy** | コンテナ＆依存関係スキャン | 建材（木材・配管）のリコール検査＆荷物X線検査 | 動かさない（イメージ検査） | **土台の Linux OS や外部 Gem** に既知の脆弱性（CVE）がないか、秘密鍵が混入していないか |

この4つは守備範囲がまったく重なっていないから、4つ揃うことで初めて「読みやすく・設計に隙がなく・正しく動き・材料まで安全なコンテナ」が保証されるんだ！

---

### 3.2 RSpec（自動テスト：アプリの動作保証ゲート）

1. **何のために使うの？**
   新機能を足したりライブラリを更新したとき、毎回人間がブラウザをポチポチ押して全パターン確認するのは大変だし見落としが起きる。RSpec は「この入力を渡したら、こういう結果が返るはず！」というテストコードを書き、コマンド1発（`bundle exec rspec`）で数秒で全機能を自動試運転してくれる。
2. **どこで設定しているの？**
   * `studio-web/Gemfile` と `cfn-generator/Gemfile`（`gem "rspec-rails"`）
   * 各サービスの `.rspec`（実行時の表示オプション設定）
   * 各サービスの `spec/spec_helper.rb`（RSpec 本体の基本設定）と `spec/rails_helper.rb`（テスト用 Rails 環境やテスト用 DB トランザクションの読み込み設定）
3. **どのファイルを参照して何をチェックしているの？**
   `bundle exec rspec` を実行すると、`spec/` フォルダ配下の `*_spec.rb` という名前のファイルをすべて自動で探し出して実行し、`app/` 配下の実際のコードを呼び出してテストする。
   * **`cfn-generator/spec/requests/api/v1/templates_spec.rb`**：
     実際に `/api/v1/generate` へ擬似 HTTP POST リクエストを3パターン投げている。
     1. EC2(Public) + RDS(Private) 構成 → `guardrails.passed` が `true` になり、VPC と RDS を含む CFn YAML が返るか？
     2. SNS + SQS の VPC レス構成 → 不要な VPC が出力されず、`AWS::SNS::Subscription` が自動結線されるか？
     3. RDS を Public Subnet に置いた危険構成 → `guardrails.passed` が `false` になり、警告メッセージが返るか？
   * **`studio-web/spec/models/architecture_spec.rb`**：
     `Architecture` モデルに入力チェック（バリデーション）や `vpc_enabled?` 判定ロジックが正しく動くかチェック。
   * **`studio-web/spec/requests/architectures_spec.rb`**：
     トップ画面 `GET /` が 200 OK で表示されるか、`POST /architectures` で PostgreSQL のレコードが1件増えるかをチェック。
     > [!IMPORTANT]
     > **モック（`allow(CfnGeneratorClient).to receive(:generate)...`）の秘密**
     > `studio-web` の単体テスト中に本物の `cfn-generator` コンテナが起動していなくてもテストできるよう、「`CfnGeneratorClient.generate` が呼ばれたら、こういう JSON が返ってきたことにする（擬似応答＝モック）」と差し替えている。これのおかげで、GitHub Actions 上で2つのサービスを完全に独立して高速並列テストできる！
4. **Phase 2 で実際に活躍した瞬間！**
   RuboCop をインストールした際、裏で `json` Gem が `3.3.2` に上がった。すると Rails 7.1 が内部で使っていた古い引数 `quirks_mode` が `json 3.x` で廃止されていたため、API リクエスト処理が壊れてしまった！これを **RSpec が即座にエラーとして検知** してくれたおかげで、`Gemfile` で `gem "json", "~> 2.7"` に固定して本番障害を未然に防ぐことができた。

---

### 3.3 RuboCop（リンター：コード規約・読みやすさゲート）

1. **何のために使うの？**
   チーム開発（や未来の自分）で「あるファイルはインデント2文字、別のファイルは4文字」「配列の括弧のスペースがバラバラ」だとコードが読みづらく、レビューでも本質でない見た目の指摘ばかりになってしまう。RuboCop は Ruby コードの「自動校正ツール」で、今回は Rails 公式が標準採用している **`rubocop-rails-omakase`**（Rails 作者たちが決めたバランスの良い標準ルールセット）を導入した。
2. **どこで設定しているの？**
   * `studio-web/.rubocop.yml` と `cfn-generator/.rubocop.yml`
   * 中身はたった3行：
     ```yaml
     inherit_gem:
       rubocop-rails-omakase: rubocop.yml
     ```
     これは「`rubocop-rails-omakase` という Gem の中に同梱されている公式ルールブック（`rubocop.yml`）をそのまま継承して使うよ！（もしプロジェクト独自の例外ルールを足したくなったらこの下に追記できるよ）」という意味。
3. **どのファイルを参照して何をチェックしているの？**
   `bundle exec rubocop` を実行すると、カレントディレクトリ配下の **すべての Ruby ファイル**（`app/**/*.rb`, `config/**/*.rb`, `db/**/*.rb`, `spec/**/*.rb`, `Gemfile`, `Rakefile`, `config.ru`）を上から読み込み、コードを動かさずに文法ツリー（AST）として解析する。
   * **チェック項目の例**：
     * `Layout/SpaceInsideArrayLiteralBrackets`：配列の中にハッシュを入れるとき `[ { key: val } ]` のようにスペースが揃っているか？
     * `Style/PercentLiteralDelimiters`：文字列配列 `%w(...)` が `%w[...]` に統一されているか？
     * `Layout/TrailingEmptyLines`：ファイルの末尾に無駄な空行が余っていないか？
4. **Phase 2 で実際にやったこと**
   初回実行で見つかったスタイル違反（`cfn-generator` で8箇所、`studio-web` で3箇所）を、`bundle exec rubocop -a`（`-a` は Safe Autocorrect＝安全な自動整形オプション）で一括きれいに整え、違反ゼロ（グリーン）にした！

---

### 3.4 Brakeman（SAST：Rails コードのセキュリティ脆弱性ゲート）

1. **何のために使うの？**
   Web アプリで一番怖いのは、悪意ある入力によってデータベースを盗み見られる **SQLインジェクション** や、偽のスクリプトを埋め込まれる **XSS（クロスサイトスクリプティング）** などの脆弱性。Brakeman は **Ruby on Rails の構造を知り尽くした専用の静的セキュリティスキャナ（SAST: Static Application Security Testing）** で、アプリを起動せずにコードの流れを追跡して危険な書き方を警告してくれる。
2. **どこで設定しているの？**
   * `studio-web/config/brakeman.yml` と `cfn-generator/config/brakeman.yml`
   * Brakeman は実行時に自動で `config/brakeman.yml` を見に行く仕組みになっている。
3. **どのファイルを参照して何をチェックしているの？**
   `bundle exec brakeman -q --no-pager` を実行すると、Rails アプリ全体の関連ファイルを横断的に読み込む：
   * `config/routes.rb`（どんな URL 入口があるか）
   * `app/controllers/**/*.rb`（Strong Parameters なしで外部入力をそのまま DB に渡していないか＝Mass Assignment 検査など）
   * `app/models/**/*.rb`（SQL 文に `where("name = '#{params[:name]}'")` のような危険な文字列埋め込みをしていないか）
   * `app/views/**/*.erb`（`raw` や `html_safe` でユーザー入力を無防備に表示して XSS にならないか）
   * `config/**` ＆ `Gemfile.lock`（CSRF 対策が有効か、サポート切れの Ruby / Rails を使っていないかなど約 80 種類の検査！）
4. **Phase 2 で学んだ本物の DevSecOps 判断（リスク受容管理）**
   初回スキャンで、Brakeman が **`EOLRails`（Rails 7.1.6 のサポート期限切れ）** を検知して終了コード `3`（エラー）を返した。
   ここで「警告が出てもエラーにしないオプション（`--no-exit-on-warn`）」を付けてしまうと、将来ほんとうに SQL インジェクションを書いてしまったときまで CI を素通りしてしまう（＝形だけのセキュリティ検査）。
   そこで今回は `config/brakeman.yml` に「参考書（Rails 7.1 対応）に合わせて意図的にバージョン固定しているため `CheckEOLRails` だけ除外する」とコードで明記（`:skip_checks: [CheckEOLRails]`）した。これにより **理由のある例外だけを許容し、SQLi や XSS に対する厳しいゲートは100%維持する** という実務の定石を実現している！

---

### 3.5 マルチステージ `Dockerfile`（開発用と本番用の決定的な違い）

Phase 1 では `Dockerfile.dev` を使ったけれど、Phase 2 では GHCR や Kubernetes（Phase 3）へ配るための **本番用 `Dockerfile`**（`studio-web/Dockerfile`, `cfn-generator/Dockerfile`）を最適化したよ。

#### なぜ開発用イメージをそのまま本番に使っちゃダメなの？
開発用イメージ（約 1.0GB）には、C 言語コンパイラ（`gcc`, `make`）や `git`、テストツール（`rspec`, `rubocop`, `brakeman`）、デバッガ（`debug`）が全部入っている。これを本番に載せると：
1. **重くて遅い**：イメージサイズが 1GB を超え、Kubernetes でサーバーを増やす（スケールアウト）ときのダウンロードに時間がかかる。
2. **セキュリティリスクが高い**：万が一コンテナに侵入されたとき、中にコンパイラや `git` やリモートデバッガがあると攻撃者の道具として悪用されてしまうし、不要なソフトが多いほど脆弱性（CVE）の数も増える。

#### マルチステージビルドの仕組み（「工場」と「出荷トラック」の分離）

```mermaid
flowchart LR
    subgraph Stage1["Stage 1: build ステージ (工場 — 最後に破棄される)"]
        B1["ruby:3.3.14-slim"] --> B2["gcc / git / libpq-dev で<br/>本番用Gemだけをビルド"]
        B2 --> B3["CSS / JS アセットを<br/>事前コンパイル"]
    end

    subgraph Stage2["Stage 2: final ステージ (出荷用コンテナ — 501MB)"]
        F1["まっさらな ruby:3.3.14-slim"] --> F2["OSセキュリティパッチ適用 +<br/>最小ランタイム(libpq5/curl)のみ導入 +<br/>標準同梱デバッガ(rdbg)削除"]
        B3 -- "完成品 (/usr/local/bundle と /rails)<br/>だけを COPY --from=build !" --> F3["非root一般ユーザー (UID 1000)<br/>に切り替えてサーバー起動"]
        F2 --> F3
    end
```

本番用 `Dockerfile`（`studio-web/Dockerfile` と `cfn-generator/Dockerfile`）に入れたプロの工夫：
* `BUNDLE_WITHOUT="development:test"`：開発・テスト専用 Gem を本番イメージから完全除外。
* **マルチステージ（`FROM base AS build` → `FROM base`）**：ビルド工具（`build-essential` 等）は `build` ステージに置き去りにして、最終ステージには完成した成果物だけを `COPY --from=build` で移し替えた。結果、**サイズを 1.02GB → 501MB（半分以下！）に軽量化**！
* **最小ランタイム `libpq5` と OS パッチ適用**：`postgresql-client` 一式ではなく通信ライブラリ `libpq5` だけに絞り、`apt-get upgrade -y` で最新の Debian セキュリティパッチを適用。
* **非 root ユーザー実行（`USER 1000:1000`）**：コンテナ内で管理者（`root`）権限でアプリを動かすと、万が一のコンテナ脱出時に被害が甚大になるため、一般ユーザー `rails`（UID 1000）を作成して実行権限を最小化した（Phase 3 の Kubernetes セキュリティ設定でもそのまま活きる！）。
* **`.dockerignore` の参照**：Docker ビルド時、自動的に各フォルダの `.dockerignore` を参照し、`log/*` や `tmp/*`、`config/master.key`（秘密鍵）がコンテナ内にコピーされないようブロックしている。
* **Phase 3（ローカル K8s）を見据えた設定調整**：
  * `config/environments/production.rb`：ローカル K8s 内の HTTP 通信が HTTPS リダイレクトで失敗しないよう、`config.force_ssl` を環境変数 `RAILS_FORCE_SSL` で切り替え可能にし、`studio-web` 単体でも CSS/JS を配信できるよう `public_file_server.enabled` を有効化。
  * `studio-web/config/database.yml`：本番環境でも開発環境と同じ `DB_PASSWORD` 環境変数名でパスワードを渡せるよう統一。

---

### 3.6 Trivy（コンテナイメージ＆依存ライブラリ・秘密情報のスキャン）

1. **何のために使うの？**
   自分たちが書いた Rails コードにバグがなくても、「コンテナの中の Linux パッケージ（例：`curl` や `openssl`）に昨日重大な脆弱性が見つかった」「使っている Gem に危険な CVE がある」「うっかり AWS アクセスキーを書いたファイルをイメージに入れてしまった」という事故を防ぐため、**完成した本番コンテナイメージを丸ごと X 線検査するツール**（Aqua Security 社製のオープンソース標準ツール）。
2. **どこで設定しているの？**
   * `.github/workflows/ci.yml` 内の `aquasecurity/trivy-action@v0.36.0` ステップ
   * リポジトリ直下の `.trivyignore`（リスク受容した CVE ID のリスト）
3. **どこを参照して何をチェックしているの？**
   Trivy はビルドされた Docker イメージの全レイヤーを展開し、次の3つを自動スキャンする：
   1. **OS パッケージ検査（`os`）**：Debian Linux にインストールされている全パッケージ一覧（`/var/lib/dpkg/status`）を読み取り、Debian の公式セキュリティ情報と照合する → **今回は HIGH / CRITICAL ともに 0件！**
   2. **言語ライブラリ検査（`library`）**：コンテナ内のすべての `*.gemspec` ファイルを探し出して、既知の脆弱性データベース（NVD / GitHub Advisory）と照合する。**すごいのは、`Gemfile` で入れた `/usr/local/bundle` だけでなく、Ruby 公式ベースイメージが最初から隠し持っていた `/usr/local/lib/ruby/gems/3.3.0/` まで隅々見つけてくれること！**
   3. **シークレット検査（`secret`）**：コンテナ内の全ファイルを走査し、API キー・秘密鍵・パスワードらしき文字列が焼き込まれていないかチェックする。
4. **Phase 2 で実際に起きたファインプレー！**
   ローカルで先行して Trivy を回したところ、Ruby 3.3 ベースイメージに最初から同梱されていたリモートデバッガ `debug-1.9.2` に **CRITICAL 脆弱性2件（`CVE-2026-162279`, `CVE-2026-162280`）** が潜んでいるのを Trivy が発見！
   すぐに両方の本番 `Dockerfile` に `gem uninstall -i /usr/local/lib/ruby/gems/3.3.0 -aIx debug` を追加して、デバッガごと物理削除して根治した。
   一方、学習参考書に合わせて固定している Rails 7.1.6 自体の既知 CVE（Rails 7.2/8.0 以降でしか修正されないもの、かつ本アプリでは未使用の Active Storage 画像変換系など）については、理由と緩和策をコメントで明記したうえで `.trivyignore` に登録し、CI 設定は **`exit-code: "1"`（新たな HIGH/CRITICAL が出たら必ず CI を失敗させてブロックする）** という厳格な運用を実現した！

---

### 3.7 GitHub Actions と GHCR（CI/CD パイプラインの全体設計）

最後に、これらすべてのツールを自動で動かす司令塔 **`.github/workflows/ci.yml`** の仕組みを上から順に理解しよう！

* **どこに置くと動くの？**
  GitHub はリポジトリ内の `.github/workflows/*.yml` という場所にある YAML ファイルを特別扱いし、そこに書かれた条件（トリガー）が満たされると、GitHub のクラウド上で真っ白な仮想 Linux マシン（`ubuntu-latest`）を自動で借りてきてコマンドを実行してくれる。

#### `ci.yml` のパイプライン構造図

```mermaid
flowchart LR
    Trigger["Push (main) または<br/>Pull Request"] --> J1["Job 1: ci-cfn-generator<br/>RuboCop -> Brakeman -> RSpec"]
    Trigger --> J2["Job 2: ci-studio-web<br/>(+ PostgreSQL コンテナ)<br/>RuboCop -> Brakeman -> RSpec"]

    J1 -- "両方合格したら (needs)" --> J3A["Job 3a: cfn-generator<br/>本番ビルド -> Trivy検査"]
    J2 -- "両方合格したら (needs)" --> J3B["Job 3b: studio-web<br/>本番ビルド -> Trivy検査"]

    J3A -- "mainブランチの時だけ!" --> PushA["GHCRへ自動Push<br/>(:latest & :sha-xxxxxxx)"]
    J3B -- "mainブランチの時だけ!" --> PushB["GHCRへ自動Push<br/>(:latest & :sha-xxxxxxx)"]
```

#### `ci.yml` の重要ポイント5選

1. **トリガー（`on:`）**：
   * `pull_request`（`main` へマージする前のレビュー段階）と、`push`（`main` へマージされた本番反映段階）の両方で自動起動する。`workflow_dispatch` も入れてあるので、GitHub の画面から手動ボタンでいつでも実行できる。
2. **並列ジョブと使い捨て DB（`services: postgres`）**：
   * `ci-cfn-generator` と `ci-studio-web` は依存関係がないので**同時並列**に走り、待ち時間を短縮している。
   * `ci-studio-web` では GitHub Actions の `services:` 機能を使って、テスト実行中だけ隣に `postgres:16-alpine` コンテナを立ち上げ、`bin/rails db:prepare` でテーブルを作ってから RSpec を走らせ、終わったら丸ごと破棄している。毎回まっさらな DB でテストできるから超清潔！
3. **`needs:` による品質ゲート**：
   * 3つ目のジョブ `container-build-scan-push` には `needs: [ ci-cfn-generator, ci-studio-web ]` が付いている。つまり **RuboCop・Brakeman・RSpec のどれか1つでも落ちたら、コンテナのビルドすら始まらずにストップする**。
4. **`matrix` と「スキャンしてから Push（Shift-Left）」**：
   * `matrix: service: [ cfn-generator, studio-web ]` と書くことで、同じビルド＆スキャン定義を2サービス分コピペせずに並列実行している。
   * **超重要なセキュリティ設計**：いきなり `push: true` で GHCR に送るのではなく、まず `load: true, push: false` でテストマシン内にイメージを作り、**Trivy の検査に合格した後にだけ** 次のステップへ進んで `docker push` している。だから「脆弱性のあるイメージが誤ってレジストリに公開されること」は絶対に起きない！
5. **GHCR（GitHub Container Registry）への認証と2種類のタグ**：
   * パスワードには、GitHub Actions が実行のたびに一時発行してくれる安全な自動トークン `${{ secrets.GITHUB_TOKEN }}`（`permissions: packages: write`）を使うため、自分でパスワードを発行・管理する必要がない。
   * `docker/metadata-action@v5` が GitHub ユーザー名の大文字（`Fumi-Tomy`）を Docker 規約通りの小文字（`fumi-tomy`）に自動変換し、2種類のタグを付ける：
     * `ghcr.io/fumi-tomy/aws-arch-studio/studio-web:latest`（常に最新の `main`）
     * `ghcr.io/fumi-tomy/aws-arch-studio/studio-web:sha-xxxxxxx`（コミット番号と1対1で紐づく**絶対に中身が変わらない不変タグ**。次の Phase 3 で Kubernetes / Argo CD から安全にデプロイやロールバックを行うときの主役になる！）

---

## 4. Phase 3 徹底解説：ローカル Kubernetes（`k3d`）と Argo CD による GitOps 宣言的運用

Phase 3 のテーマは **「人間がコマンドを手打ちしてサーバーを直す運用を卒業し、Git リポジトリの設計図（YAML）に書くだけで、壊れても勝手に直り・無停止で更新される宣言的基盤（GitOps）を作ること」** だよ！

> [!NOTE]
> **コマンド手順と実験ログの完全収録先**
> この章では全体の仕組みと学びのストーリーを解説するよ。Phase 3 で実際に叩いた全コマンド・作成／編集したファイル・生ログ出力・手元での再現手順は **[Phase 3 実践・実験再現ログ](./experiments/phase3_k8s_and_gitops_experiments.md)** にすべて時系列で記録してあるから、あわせて参照してね！

---

### 4.1 `k3d` と 3ノード Kubernetes クラスタの裏側（`k8s/k3d-cluster.yaml`）

1. **何のために使うの？（Why）**
   Docker Compose は個人の開発には最高だけれど、「コンテナが死んだら別サーバーで立ち上げ直す」「2台以上に負荷分散しながら無停止で新バージョンへ入れ替える」といった本番クラスタ機能は持っていない。**`k3d`** は軽量 Kubernetes である `k3s` を Docker コンテナとして動かすことで、自分の PC の上でわずか40秒でマルチノード K8s クラスタを再現できるツールだ。
2. **どこで設定し、何が動いているの？（Where / What & How）**
   * 設定ファイル：`k8s/k3d-cluster.yaml`
   * `servers: 1`（司令塔となるコントロールプレーン1台）と `agents: 2`（実際にアプリ Pod が分散配置されるワーカーノード2台）を定義。
   * ポート設定 `8080:80` により、Docker Compose（`localhost:3000`）と干渉することなく、Windows ブラウザの `http://localhost:8080` からクラスタ入口の **Traefik Ingress Controller（AWS ALB 役）** へ通信が届くようになっている。

---

### 4.2 `compose.yaml` から 8種類の K8s マニフェストへの翻訳マップ（AWS 対比）

`k8s/base/` 配下に作成したマニフェスト群の役割を、AWS 経験者向けに整理しよう（個別の詳しい図解は [カテゴリ 08：ローカル Kubernetes とマニフェスト設計](./catalog/08_kubernetes_and_k3d.md) を参照！）：

| ファイル名 | K8s リソース | AWS で例えると？ | 何を担当している？ |
| :--- | :--- | :--- | :--- |
| `00-namespace.yaml` | `Namespace` | 専用 VPC / 環境枠 | `aws-arch-studio` 空間を作り、Argo CD や監視基盤と部屋を分離 |
| `01-configmap.yaml` | `ConfigMap` | SSM Parameter Store | `DB_HOST`, `CFN_GENERATOR_URL`, `PIDFILE=/tmp/server.pid` 等の環境変数 |
| `02-secret.yaml` | `Secret` | Secrets Manager | `DB_PASSWORD` と本番 Rails 必須の Cookie 署名鍵 `SECRET_KEY_BASE` |
| `03-postgres.yaml` | `StatefulSet` + `Service` | RDS + EBS 永続ディスク | 固定名 `postgres-0` と 1Gi の永続ボリューム（PVC）を1対1で紐づけてデータ保護 |
| `04-db-migrate-job.yaml` | `Job` (+ `initContainers`) | ECS ワンショットタスク | DB のポート開通を待ってから `bin/rails db:prepare` を1回だけ安全に実行 |
| `05-cfn-generator.yaml` | `Deployment` + `Service` | ECS Service + 内部 NLB | 非root(UID 1000) で API Pod を2台維持し、クラスタ内部のみ `3001` 番で公開 |
| `06-studio-web.yaml` | `Deployment` + `Service` | ECS Service + TG | 非root(UID 1000) で Web Pod を別ノードに2台分散維持 |
| `07-ingress.yaml` | `Ingress` | ALB リスナールール | 外部（`localhost:8080`）からの HTTP アクセスを `studio-web` のみに中継 |
| `kustomization.yaml` | `Kustomization` | CFn 親テンプレート | 全 YAML を束ね、GHCR の不変イメージタグ `:sha-9a2f4e1` を一括指定 |

* **初回デプロイで学んだ ConfigMap の威力（`PIDFILE` トラブルシュート）**：
  マイグレーションを `Job` に分離するため Web/API コンテナを `bundle exec puma` で直接起動したところ、コンテナ内に空の `tmp/pids/` フォルダがなく `CrashLoopBackOff` が発生した。このとき `kubectl logs` で原因を即特定し、**コンテナイメージを一切再ビルドすることなく `01-configmap.yaml` に `PIDFILE: "/tmp/server.pid"` を1行追加しただけで解決できた**！

---

### 4.3 K8s 運用実験で実証した「自己修復・無停止更新・防波堤ロールバック」

実際にクラスタを動かしながら行った3つの運用実験（詳細ログは [Phase 3 実験記録 §3〜§5](./experiments/phase3_k8s_and_gitops_experiments.md#3-実験記録-3-1step-3-実験pod-強制削除による自己修復self-healingと永続データ生存確認)）で、以下の本番メカニズムを確認した：

1. **自己修復（Self-Healing）と永続データの生存**：
   `studio-web` Pod と `postgres-0` Pod を同時に強制削除しても、2秒後に代替 Pod が自動生成され、8秒後には同じ PVC（1Gi ディスク）を再マウントして保存済みアーキテクチャデータが無傷で復旧した（さらに DB の IP 変更直後に起きるコネクションプール再接続のリアルな挙動も観察できた！）。
2. **無停止ローリングアップデートと `lifecycle.preStop`**：
   150ms 間隔で連続アクセスしながら更新した際、最初は Pod 終了時の Traefik 切り離し伝播ラグ（約0.5秒）で80回中3回の瞬断が見えたが、`lifecycle.preStop: ["sleep", "5"]`（AWS ALB の Deregistration Delay 相当）を両 Deployment に追加したことで通信取りこぼしを劇的に解消できた。
3. **異常イメージに対する防波堤**：
   わざと壊れたイメージタグ `broken-v999` を投入しても、`maxUnavailable: 0` と `readinessProbe`（`/up`）が防波堤となって **既存の健康な2台を1台も止めずに HTTP `200 OK` を死守** した。そして `kubectl rollout undo` の際に K8s が出した「手動ロールバックは YAML とのズレ（ドリフト）を生む」という警告が、そのまま Argo CD 導入の動機へと繋がった！

---

### 4.4 Kustomize と Argo CD による Pull 型 GitOps（自動同期＆ドリフト自動修復）

最後に、`argocd` Namespace へ **Argo CD** を導入し（管理画面：`http://argocd.localhost:8080`）、`k8s/argocd/application.yaml` で GitHub リポジトリとクラスタを直結した（詳しい仕組みは [カテゴリ 09：Kustomize と Argo CD による Pull 型 GitOps](./catalog/09_gitops_argocd_kustomize.md) を参照！）。

1. **ドリフト自動修復（`selfHeal: true`）**：
   人間が勝手に `kubectl scale --replicas=1` で Pod を1台に減らしても、**1秒未満で Argo CD が Git 上の設計図（`replicas: 2`）との不一致を検知して強制的に2台へ戻す**ことを確認した。
2. **`git push` だけでの自動デプロイ ＋ `PreSync` マイグレーション**：
   `01-configmap.yaml` を編集して GitHub へ `git push` しただけで、`kubectl apply` を一切叩かずに Argo CD が新コミットを検知 → **`PreSync` フックの DB マイグレーション `Job` を先行実行して成功確認** → 本体のリソースを自動同期する一連の GitOps パイプラインが完成した！

---

## 5. NotebookLM / 復習用の理解度チェック質問リスト

このノートブックを読んだあと、自分の言葉で説明できるか試したり、NotebookLM に貼り付けて対話練習するための質問集だよ！

1. `Dockerfile.dev`（開発用）と `Dockerfile`（本番マルチステージ用）はどう使い分けていて、なぜ本番用はサイズが半分以下になったの？
2. `RuboCop`・`Brakeman`・`RSpec`・`Trivy` の4つは、それぞれ「どのファイルを見て」「何種類の違う問題」を見つけているの？
3. `Brakeman` の `config/brakeman.yml` や、`Trivy` の `.trivyignore` を使った「リスク受容（例外管理）」は、なぜスキャン自体をオフにするより優れているの？
4. Pull Request を出したときと、`main` ブランチにマージしたときで、`.github/workflows/ci.yml` の動きはどう変わる？
5. ブラウザで「プリセットから生成」ボタンを押したとき、`studio-web`・`cfn-generator`・`postgres` の3つのコンテナの間でどんなデータがどの順番で流れている？
6. Web アプリ（`studio-web`）には `Deployment` を使い、データベース（`postgres`）には `StatefulSet` を、DB マイグレーションには `Job` を使い分けたのはなぜ？
7. Kubernetes の `readinessProbe`・`livenessProbe`・`lifecycle.preStop` の3つは、それぞれどんな事故を防いでいる？
8. 外から `kubectl apply` を叩く従来の方式と比べて、Argo CD を使った「Pull 型 GitOps」と不変タグ `:sha-xxxxxxx` の組み合わせは何が嬉しいの？

---

*（次章予告：Phase 4 では Rails のログを JSON 構造化ログに進化させ、Helm で Prometheus・Loki・Grafana をクラスタに導入して、コンテナ間のメトリクス可視化と障害追跡（Observability）を実践するよ！）*
