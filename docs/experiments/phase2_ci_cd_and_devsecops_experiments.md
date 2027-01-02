# Phase 2 実践・実験再現ログ：CI/CD パイプライン構築・マルチステージビルド・DevSecOps スキャン

| 項目 | 内容 |
| :--- | :--- |
| **対象フェーズ** | **Phase 2：CIパイプラインとコンテナレジストリ自動化（品質ゲートとDevSecOps）** |
| **紐づく統合ノート** | [LEARNING_NOTEBOOK.md（第3章：Phase 2 徹底解説）](../LEARNING_NOTEBOOK.md#3-phase-2-徹底解説ci品質ゲートdevsecopsコンテナレジストリ自動化) |
| **紐づく技術カタログ** | [01_Gitブランチ運用とOS差分吸収](../catalog/01_git_and_os_diff.md) / [02_Docker・マルチステージビルド・Compose](../catalog/02_docker_and_containers.md) / [05_コード品質と自動テスト（RuboCop・RSpec）](../catalog/05_quality_gates_rspec_rubocop.md) / [06_DevSecOpsセキュリティ検査（Brakeman・Trivy）](../catalog/06_devsecops_brakeman_trivy.md) / [07_CI_CD自動化とGHCR（GitHub_Actions）](../catalog/07_cicd_github_actions_ghcr.md) |
| **対象ブランチ** | `feat/phase2-ci-cd` → `main`（Pull Request #1） |

このドキュメントは、Phase 2 の中で実施した**すべての環境準備・ファイル作成／編集・コマンド操作・トラブルシュート・セキュリティスキャン検証の過程と実際の出力ログ**を時系列でそのまま記録した再現ノートである。「裏でどんな設定をして、どのコマンドを叩いて、どんなエラーをどう乗り越えたのか」を後から見返したり、手元で同じ品質チェックやイメージスキャンを再実行したいときにそのまま手順書として使える。

---

## 目次

1. [操作記録 1（Step 1-1）：作業ブランチ作成と `RuboCop`・`Brakeman` の導入・自動整形](#1-操作記録-1step-1-1作業ブランチ作成と-rubocopbrakeman-の導入自動整形)
2. [トラブルシュート記録 1（Step 1-2）：`Brakeman` の `EOLRails` 検出と `json 3.x` 互換性エラーの解決](#2-トラブルシュート記録-1step-1-2brakeman-の-eolrails-検出と-json-3x-互換性エラーの解決)
3. [操作記録 2（Step 2）：本番用マルチステージ `Dockerfile` と本番設定の最適化・サイズ半減検証](#3-操作記録-2step-2本番用マルチステージ-dockerfile-と本番設定の最適化サイズ半減検証)
4. [操作＆セキュリティ実験記録 3（Step 3-1）：ローカル先行 `Trivy` スキャンによる CRITICAL 脆弱性の発見・根治・リスク受容](#4-操作セキュリティ実験記録-3step-3-1ローカル先行-trivy-スキャンによる-critical-脆弱性の発見根治リスク受容)
5. [操作記録 4（Step 3-2 & Step 4）：GitHub Actions CI/CD パイプライン（`.github/workflows/ci.yml`）の構築](#5-操作記録-4step-3-2--step-4github-actions-cicd-パイプラインgithubworkflowsciymlの構築)
6. [操作＆トラブルシュート記録 5（Step 5）：GitHub Push・PR #1 の `Permission denied` 解決・`main` マージ後の GHCR 自動納品](#6-操作トラブルシュート記録-5step-5github-pushpr-1-の-permission-denied-解決main-マージ後の-ghcr-自動納品)

---

## 1. 操作記録 1（Step 1-1）：作業ブランチ作成と `RuboCop`・`Brakeman` の導入・自動整形

### 1.1 目的
`main` ブランチを保護しながら開発を進めるために作業ブランチ `feat/phase2-ci-cd` を切り、`studio-web` と `cfn-generator` の両サービスにコード規約リンター（`rubocop-rails-omakase`）と Rails 向け静的セキュリティ解析（`brakeman`）を導入してローカルコンテナ上で実行できるようにする。

### 1.2 編集・新規用意したファイル

1. **編集：`studio-web/Gemfile` および `cfn-generator/Gemfile`**
   `group :development, :test do` ブロック内に、本番環境には持ち込まない開発・テスト専用 Gem として以下の2行を追記した（Web サーバー起動時に自動読み込みさせないよう `require: false` を指定）。
   ```ruby
   group :development, :test do
     gem "debug", platforms: %i[ mri windows ]
     # 自動テスト（CI品質ゲートの主役）
     gem "rspec-rails", "~> 6.1"
     # コード規約リンター（Rails公式標準ルール）
     gem "rubocop-rails-omakase", require: false
     # Rails向け静的セキュリティ脆弱性スキャナ（SAST）
     gem "brakeman", require: false
   end
   ```

2. **新規作成：`studio-web/.rubocop.yml` および `cfn-generator/.rubocop.yml`**
   両サービスのルート直下に、Rails 公式のおまかせ規約を継承する設定ファイルを作成した。
   ```yaml
   # Omakase Ruby styling for Rails
   inherit_gem:
     rubocop-rails-omakase: rubocop.yml
   ```

### 1.3 実行したコマンド（Windows PowerShell）
```powershell
# 1. 作業用ブランチを作成して切り替え
git checkout -b feat/phase2-ci-cd

# 2. 両サービスのコンテナ内で bundle install を実行して Gemfile.lock を更新し、初回 RuboCop を実行
docker compose run --rm --no-deps cfn-generator bash -c "bundle install && bundle exec rubocop && bundle exec brakeman --no-pager"
docker compose run --rm --no-deps studio-web bash -c "bundle install && bundle exec rubocop && bundle exec brakeman --no-pager"
```

### 1.4 初回実行の出力ログ（スタイル違反の検出）
```text
# --- cfn-generator 側の出力 ---
Bundle complete! 8 Gemfile dependencies, 92 gems now installed.
Inspecting 24 files
C.......C.C.............

Offenses:
Gemfile:47:1: C: [Correctable] Layout/TrailingEmptyLines: 1 trailing blank lines detected.
app/models/cfn_builder.rb:84:23: C: [Correctable] Layout/SpaceInsideArrayLiteralBrackets: Use space inside array brackets.
            "Tags" => [{ "Key" => "Name", "Value" => logical_id }]
                      ^
...
config/application.rb:29:33: C: [Correctable] Style/PercentLiteralDelimiters: %w-literals should be delimited by [ and ].
    config.autoload_lib(ignore: %w(assets tasks))
                                ^^^^^^^^^^^^^^^^
24 files inspected, 14 offenses detected, 8 offenses autocorrectable

# --- studio-web 側の出力 ---
Bundle complete! 15 Gemfile dependencies, 101 gems now installed.
Inspecting 33 files
C............C...............C...

Offenses:
Gemfile:68:1: C: [Correctable] Layout/TrailingEmptyLines: 1 trailing blank lines detected.
config/application.rb:29:33: C: [Correctable] Style/PercentLiteralDelimiters: %w-literals should be delimited by [ and ].
spec/models/architecture_spec.rb:15:91: C: [Correctable] Layout/SpaceInsideArrayLiteralBrackets: Use space inside array brackets.
33 files inspected, 4 offenses detected, 3 offenses autocorrectable
```
* Phase 1 で作成したコードの中に、配列＋ハッシュ括弧内のスペース不足（`[{ ... }]` → `[ { ... } ]`）、`%w(...)` の括弧表記、末尾の余分な空行があり、RuboCop が終了コード `1` で停止した（そのため `&&` で繋いでいた後続の `brakeman` はまだ実行されなかった）。

### 1.5 自動整形コマンドの実行と書き換わったファイル
```powershell
# 新しく追加した Gem を開発用 Docker イメージにも焼き直す
docker compose build

# rubocop -a (安全な自動修正) をかけてコードを一括整形
docker compose run --rm --no-deps cfn-generator bundle exec rubocop -a
docker compose run --rm --no-deps studio-web bundle exec rubocop -a
```
* この自動整形により、`cfn-generator/app/models/cfn_builder.rb`、`cfn-generator/config/application.rb`、`studio-web/config/application.rb`、`studio-web/spec/models/architecture_spec.rb`、および両 `Gemfile` のスタイルが自動修正され、`24 files inspected, no offenses detected` / `33 files inspected, no offenses detected`（違反ゼロ）になった。

---

## 2. トラブルシュート記録 1（Step 1-2）：`Brakeman` の `EOLRails` 検出と `json 3.x` 互換性エラーの解決

### 2.1 現象①：Brakeman 初回実行で `EOLRails` 警告（終了コード 3）が発生
RuboCop が通った状態で `bundle exec brakeman -q --no-pager` を走らせたところ、以下のレポートが出力されてコマンドが終了コード `3` で停止した。

```text
== Brakeman Report ==
Application Path: /app
Rails Version: 7.1.6
Brakeman Version: 8.1.1
...
== Overview ==
Controllers: 2
Models: 1
Templates: 1
Errors: 0
Security Warnings: 1

== Warnings ==
Confidence: High
Category: Unmaintained Dependency
Check: EOLRails
Message: Support for Rails 7.1.6 ended on 2025-10-01
File: Gemfile.lock
Line: 165
```

#### 用意したファイル（理由付きリスク受容の設定）
本プロジェクトでは学習用参考書に合わせて意図的に Rails 7.1 系を固定しているため、スキャン全体を甘くする `--no-exit-on-warn` は使わず、両サービスに **`config/brakeman.yml`** を新規作成して `CheckEOLRails` のみを明示的に除外した。

* **新規作成：`cfn-generator/config/brakeman.yml` および `studio-web/config/brakeman.yml`**
  ```yaml
  ---
  # 学習用参考書（Rails 7.1対応）に合わせて意図的に Rails 7.1 系を固定しているため、
  # フレームワークEOL警告のみ明示的にリスク受容（除外）し、
  # SQLインジェクション・XSS・RCE等のコード脆弱性ゲートは厳格に維持する。
  :skip_checks:
    - CheckEOLRails
  ```
* これにより Brakeman の出力が `Security Warnings: 0 / No warnings found` となり、SQLi や XSS 等の約79項目の検査ゲートを維持したままパスするようになった。

---

### 2.2 現象②：RuboCop 追加後に RSpec を回したら `unknown keyword: quirks_mode` で全滅！
続けて既存の自動テスト `bundle exec rspec` を実行したところ、Phase 1 では通っていたテストが以下のエラーで失敗した。

```text
Failures:
  1) POST /api/v1/generate VPCあり推奨構成（EC2 Public + RDS Private）でガードレールに合格し、CFn YAMLを返すこと
     Failure/Error: post "/api/v1/generate", params: payload, as: :json

     ArgumentError:
       unknown keyword: quirks_mode
     # /usr/local/bundle/gems/json-3.3.2/lib/json/common.rb:388:in `generate'
     # ./spec/requests/api/v1/templates_spec.rb:18:in `block (2 levels) in <top (required)>'

Finished in 0.90633 seconds
3 examples, 3 failures
```

* **原因**：`rubocop-rails-omakase` を `bundle install` した際、依存ライブラリとして最新の `json 3.3.2` がインストールされた。しかし `json 3.x` では古い引数 `quirks_mode` が廃止されており、内部でその引数を渡していた Rails 7.1 の JSON エンコーダがクラッシュしていた。

#### 編集したファイルと解決コマンド
* **編集：`cfn-generator/Gemfile` および `studio-web/Gemfile`**
  `json` Gem がメジャーバージョン `3.x` に上がらないよう、`2.x` 系（`~> 2.7`）に固定する記述を追加した。
  ```ruby
  # Rails 7.1 は json 3.x で廃止された quirks_mode 引数を使用するため 2.x 系に固定する
  gem "json", "~> 2.7"
  ```

* **実行したコマンド（ダウングレード反映＋3大チェック一括検証＋開発イメージ再ビルド）**：
  ```powershell
  # PostgreSQL を起動した状態で、両サービスの json Gem 更新と全チェックを実行
  docker compose up -d postgres

  docker compose run --rm --no-deps cfn-generator bash -c "bundle update json && bundle exec rubocop && bundle exec brakeman -q --no-pager && bundle exec rspec"

  docker compose run --rm studio-web bash -c "bundle update json && bin/rails db:prepare RAILS_ENV=test && bundle exec rubocop && bundle exec brakeman -q --no-pager && bundle exec rspec"

  # 更新された Gemfile.lock で開発用イメージを再ビルド
  docker compose build
  ```

* **実際の出力ログ（オールグリーン回復！）**：
  ```text
  Fetching json 2.21.2 (was 3.3.2)
  Installing json 2.21.2 (was 3.3.2) with native extensions
  Note: json version regressed from 3.3.2 to 2.21.2
  Inspecting 24 files -> 24 files inspected, no offenses detected
  Brakeman Report -> Security Warnings: 0 (No warnings found)
  RSpec -> 3 examples, 0 failures
  ```
  `studio-web` 側も同様に RuboCop・Brakeman・RSpec のすべてがエラーゼロで通過した。「新しいツールや Gem を1つ足したときの思わぬ互換性破壊を RSpec が即座に食い止める」という品質ゲートの威力をローカルで実証できた。

---

## 3. 操作記録 2（Step 2）：本番用マルチステージ `Dockerfile` と本番設定の最適化・サイズ半減検証

### 3.1 目的
`rails new` が初期生成していた本番用 `Dockerfile` と本番環境設定を見直し、① イメージサイズの半減（不要パッケージとテスト用 Gem の除外）、② セキュリティ強化（OS パッチ適用・固定 UID 1000 の非 root 実行）、③ Phase 3（ローカル Kubernetes）での内部 HTTP 通信および環境変数統一に対応する。

### 3.2 編集したファイル一覧と設定変更箇所

| 編集ファイル | 変更前の課題 | 実施した設定変更の内容 |
| :--- | :--- | :--- |
| **`cfn-generator/Dockerfile`** | `BUNDLE_WITHOUT="development"` のみで `:test` Gem が残る、`libyaml-dev` 不足、ポートが `3000` のまま | `BUNDLE_WITHOUT="development:test"`、`PORT="3001"` / `EXPOSE 3001`、ビルドステージに `libyaml-dev` 追加、最終ステージで `apt-get upgrade -y`、固定 `UID/GID 1000` の非 root ユーザー実行に変更 |
| **`studio-web/Dockerfile`** | 未使用の `libvips` や巨大な `postgresql-client` 一式が最終イメージに含まれていた | ビルドから `libvips` を削除し `libyaml-dev` を追加、最終ステージの DB 部品を最小ランタイム **`libpq5`** のみに変更、`apt-get upgrade -y`、固定 `UID/GID 1000` 非 root 化 |
| **`studio-web/config/database.yml`** | `production:` のみ `STUDIO_WEB_DATABASE_PASSWORD` 固定で開発環境と変数名が違った | `DB_NAME` / `DB_USER` / `DB_PASSWORD` 環境変数で統一的に注入できるよう変更（従来変数へのフォールバックも維持） |
| **`studio-web/config/environments/production.rb`** | `config.force_ssl = true` 固定のためローカル K8s の HTTP 通信が 301 リダイレクトで失敗する | `config.force_ssl = ENV["RAILS_FORCE_SSL"] == "true"` に変更し、さらに NGINX なしでも CSS/JS を配れるよう `config.public_file_server.enabled = ENV["RAILS_SERVE_STATIC_FILES"] != "false"` を有効化 |
| **`cfn-generator/config/environments/production.rb`** | `config.force_ssl = true` 固定のため内部 API 呼び出し（`http://cfn-generator:3001`）が弾かれる | `config.force_ssl = ENV["RAILS_FORCE_SSL"] == "true"` に変更 |

### 3.3 実行したコマンド（本番ビルドと開発イメージとのサイズ比較）
```powershell
# 本番用マルチステージ Dockerfile で両イメージをテストビルド
docker build -t cfn-generator:prod-test ./cfn-generator
docker build -t studio-web:prod-test ./studio-web

# 開発用イメージ (08_pfe-*) と本番用イメージ (*:prod-test) のサイズを比較
docker images --format "table {{.Repository}}:{{.Tag}}`t{{.Size}}" | Select-String -Pattern "prod-test|08_pfe|REPOSITORY"

# 設定ファイル (.rb) 編集後に RuboCop 違反がないか再チェック
docker compose run --rm --no-deps cfn-generator bundle exec rubocop
docker compose run --rm --no-deps studio-web bundle exec rubocop
```

### 3.4 実際の出力ログ（サイズ半分以下を達成！）
```text
REPOSITORY:TAG                        SIZE
studio-web:prod-test                  501MB
cfn-generator:prod-test               466MB
08_pfe-studio-web:latest              1.02GB
08_pfe-cfn-generator:latest           964MB
```
* コンパイラ（`build-essential`）を `build` ステージに閉じ込めて破棄し、テスト用 Gem と不要パッケージを削ぎ落としたことで、**両サービスともイメージサイズが半分以下（約 51% 削減）** になった！

---

## 4. 操作＆セキュリティ実験記録 3（Step 3-1）：ローカル先行 `Trivy` スキャンによる CRITICAL 脆弱性の発見・根治・リスク受容

### 4.1 目的
いきなり GitHub Actions 上で Trivy を動かして手探りで失敗を繰り返すのではなく、ローカルで同じ `aquasec/trivy` コンテナを使って本番イメージを先行スキャンし、何が検出されるかを正確に分析・対処する。

### 4.2 初回スキャンコマンドと実際の検出ログ
```powershell
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:latest image --severity HIGH,CRITICAL --ignore-unfixed cfn-generator:prod-test
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:latest image --severity HIGH,CRITICAL --ignore-unfixed studio-web:prod-test
```

**実際のスキャン結果サマリ：**
```text
Report Summary
┌────────────────────────────────────────────────────────┬──────────┬─────────────────┬─────────┐
│                         Target                         │   Type   │ Vulnerabilities │ Secrets │
├────────────────────────────────────────────────────────┼──────────┼─────────────────┼─────────┤
│ cfn-generator:prod-test (debian 13.8)                  │  debian  │        0        │    -    │
└────────────────────────────────────────────────────────┴──────────┴─────────────────┴─────────┘

Ruby (gemspec)
==============
Total: 11 (HIGH: 6, CRITICAL: 5)
- actionpack (7.1.6)    : CVE-2026-126081 (HIGH, Fixed in ~> 8.0.5)
- activestorage (7.1.6) : CVE-2026-122006 等 6件 (CRITICAL/HIGH, Fixed in >= 7.2.3.1 / >= 8.0.5.2)
- activesupport (7.1.6) : CVE-2026-126080, CVE-2026-33176 (HIGH, Fixed in >= 7.2.3.1 / >= 8.0.5.2)
- debug (usr/local/lib/ruby/gems/3.3.0/specifications/debug-1.9.2.gemspec) :
    CVE-2026-162279 (CRITICAL, Fixed in 1.11.2) - Remote debugger cookie check issue
    CVE-2026-162280 (CRITICAL, Fixed in 1.11.2) - Remote rdbg cookie bypass
```

### 4.3 分析と実施した2段階の対策（試行錯誤の過程を含む）

1. **OS レイヤー（Debian 13.8）は脆弱性 0 件！**
   `apt-get upgrade -y` と `libpq5` 最小構成が効き、OS パッケージ 104 個すべてがクリーンだった。
2. **対策①（根治）：Ruby ベースイメージ標準同梱の `debug-1.9.2`（リモートデバッガ）を物理削除！**
   * `BUNDLE_WITHOUT="development:test"` でアプリの `/usr/local/bundle` からは除外していたにもかかわらず、公式 `ruby:3.3.14-slim` イメージ自体のシステム領域（`/usr/local/lib/ruby/gems/3.3.0`）に古い `debug-1.9.2` が同梱されていた。
   * **試行1（失敗）**：`Dockerfile` に `gem uninstall -aIx debug` を追記してビルドしたところ、以下のエラーが発生。
     ```text
     ERROR:  While executing gem ... (Gem::InstallError)
         debug is not installed in GEM_HOME, try:
         gem uninstall -i /usr/local/lib/ruby/gems/3.3.0 debug
     ```
     （公式 Ruby イメージでは `GEM_HOME=/usr/local/bundle` に向いているため、標準領域 `-i /usr/local/lib/ruby/gems/3.3.0` の明示が必要だった！）
   * **試行2（成功）**：両サービスの `Dockerfile` 最終ステージを以下のように修正して再ビルド。
     ```dockerfile
     gem uninstall -i /usr/local/lib/ruby/gems/3.3.0 -aIx debug
     ```
     ビルドログに `Removing rdbg` / `Successfully uninstalled debug-1.9.2` が出力され、本番イメージからリモートデバッガと CRITICAL 脆弱性2件が物理的に完全消滅した！
3. **対策②（リスク受容）：参考書固定の Rails 7.1.6 既知 CVE 9件を `.trivyignore` で台帳管理**
   * **新規作成：リポジトリ直下の `.trivyignore`**
     Rails 7.2 / 8.0 以降でしか修正されない9件の CVE ID を記載し、「参考書対応のためのバージョン固定であること」「Active Storage のファイルアップロードや ImageMagick / `libvips` は本アプリで不使用・未導入で悪用経路がないこと（緩和策）」をコメントで明記した。
   * **ローカル検証で見つけたもう1つの知見**：高速化のために `--skip-java-db-update` を付けたところ、初回実行（キャッシュが空の状態）では `ERROR [javadb] The first run cannot skip downloading Java DB` で異常終了することが判明したため、GitHub Actions の `ci.yml` からはこのオプションを外し、`trivy-action` 標準のキャッシュ機構に任せる設計にした。

### 4.4 再スキャン（`--exit-code 1`）と本番コンテナ起動スモークテストの再現コマンド
```powershell
# 1. debug Gem 削除後の本番イメージを再ビルド
docker build -t cfn-generator:prod-test ./cfn-generator
docker build -t studio-web:prod-test ./studio-web

# 2. CI 本番と同じ厳格条件 (--exit-code 1, vuln + secret, .trivyignore 適用) で両イメージをスキャン
docker run --rm -v trivy_cache:/root/.cache/ -v "${PWD}:/work" -v /var/run/docker.sock:/var/run/docker.sock `
  aquasec/trivy:latest image --exit-code 1 --severity HIGH,CRITICAL --ignore-unfixed --scanners vuln,secret `
  --ignorefile /work/.trivyignore cfn-generator:prod-test

docker run --rm -v trivy_cache:/root/.cache/ -v "${PWD}:/work" -v /var/run/docker.sock:/var/run/docker.sock `
  aquasec/trivy:latest image --exit-code 1 --severity HIGH,CRITICAL --ignore-unfixed --scanners vuln,secret `
  --ignorefile /work/.trivyignore studio-web:prod-test

# 3. 非 root (UID 1000) の本番イメージがエラーなく起動し、/up ヘルスチェックに 200 OK で応答するかスモークテスト
docker run -d --rm --name cfn-smoke -e SECRET_KEY_BASE=dummy_secret_for_smoke_test_1234567890abcdef -p 13001:3001 cfn-generator:prod-test
Start-Sleep -Seconds 5
curl.exe -fsS http://localhost:13001/up
docker stop cfn-smoke

# 4. 検証用の一時イメージ・ボリューム・コンテナをお掃除
docker rmi cfn-generator:prod-test studio-web:prod-test
docker volume rm trivy_cache
docker compose down
```

**実際の出力ログ：**
```text
Legend:
- '-': Not scanned
- '0': Clean (no security findings detected)
(両イメージとも終了コード 0 で合格！)

<!DOCTYPE html><html><body style="background-color: green"></body></html>
```

---

## 5. 操作記録 4（Step 3-2 & Step 4）：GitHub Actions CI/CD パイプライン（`.github/workflows/ci.yml`）の構築

### 5.1 新規用意したファイル
* **`.github/workflows/ci.yml`**（全180行）
  * 事前に `gh api repos/aquasecurity/trivy-action/releases/latest` と `action.yaml` を確認し、実在する最新安定タグ `aquasecurity/trivy-action@v0.36.0` と正確な入力パラメータ名を指定して記述した。
  * **構成した3つのジョブ**：
    1. `ci-cfn-generator`：`ubuntu-latest` 上で `ruby/setup-ruby@v1`（`bundler-cache: true`）を使い、`rubocop` → `brakeman` → `rspec` を実行。
    2. `ci-studio-web`：`services: postgres`（`postgres:16-alpine`）を相乗り起動し、`rubocop` → `brakeman` → `bin/rails db:prepare` → `rspec` を並列実行。
    3. `container-build-scan-push`：`needs: [ ci-cfn-generator, ci-studio-web ]` でテスト合格後にのみ起動。`matrix.service` で2サービス並列にマルチステージビルド（`load: true, push: false`）→ **Trivy スキャン（`exit-code: "1"`）** を実行し、`main` ブランチへの Push 時のみ `GITHUB_TOKEN`（`packages: write`）で `ghcr.io/fumi-tomy/aws-arch-studio/<service>` へ `:latest` と `:sha-xxxxxxx` タグを自動 Push。

### 5.2 ローカルコミット操作
```powershell
git status -s
git add -A
git commit -m "feat: add Phase 2 CI/CD pipeline, DevSecOps scans, and optimized production Dockerfiles"
```
（※その後、学習ノートブック `docs/LEARNING_NOTEBOOK.md`、カテゴリ別カタログ `docs/catalog/01〜07`、Google ドライブ自動同期規約 `AGENTS.md` / `docs/gdrive_sync.json` も作成して同ブランチへ追加コミットした。）

---

## 6. 操作＆トラブルシュート記録 5（Step 5）：GitHub Push・PR #1 の `Permission denied` 解決・`main` マージ後の GHCR 自動納品

### 6.1 トラブルシュート①：SourceTree からの Push 時に起きた2段階の認証エラー

1. **第1のエラー（古いアカウントキャッシュ）**：
   ```text
   remote: Invalid username or token. Password authentication is not supported for Git operations.
   ```
   * **調査操作**：`.git/sourcetreeconfig.json` と `cmdkey /list` を確認したところ、SourceTree 側に過去の別アカウント設定（2025年時点のキャッシュ）が残っており、システム Git ではなく内蔵設定を参照していた。SourceTree の「オプション → 認証」の更新と「Git タブ → システム Git を使用」への統一で突破！

2. **第2のエラー（OAuth アプリの `workflow` スコープ制限と二重鍵キャッシュ）**：
   ```text
   ! [remote rejected] feat/phase2-ci-cd -> feat/phase2-ci-cd (refusing to allow an OAuth App to create or update workflow `.github/workflows/ci.yml` without `workflow` scope)
   ```
   * **原因**：SourceTree 標準の「OAuth」ボタンが取得するトークンには `.github/workflows/*.yml` を変更するための `workflow` 権限が含まれていない。さらに GitHub で `repo` + `workflow` 付きの Personal Access Token（PAT）を発行して SourceTree に登録し直しても、`cmdkey /list` 上に `git:https://Fumi-Tomy@github.com`（新 PAT）と `git:https://github.com`（古い `workflow` 権限なしトークン）が二重に存在し、リモート URL が後者を優先参照していた。
   * **解決コマンド**：
     ```powershell
     # 古いトークンが残っていた資格情報エントリを削除し、リモートURLを Fumi-Tomy@ 付きに統一
     cmdkey /delete:git:https://github.com
     git remote set-url origin https://Fumi-Tomy@github.com/Fumi-Tomy/aws-arch-studio.git
     ```
     これにより SourceTree の「プッシュ」ボタンから `feat/phase2-ci-cd` ブランチが一発で Push 可能になった！

---

### 6.2 トラブルシュート②：PR #1 の初回 CI で `bin/rails: Permission denied` が発生！

GitHub 上で Pull Request #1（`feat/phase2-ci-cd` → `main`）を作成すると自動で GitHub Actions が起動した。
* `cfn-generator: Lint, SAST & RSpec` → **50秒で `SUCCESS`（一発合格！）**
* `Container Build, Trivy & GHCR` → 片方のテスト失敗により品質ゲートが作動し **`SKIPPED`（自動停止！）**
* `studio-web: Lint, SAST & RSpec` → RuboCop と Brakeman に合格した直後、`Prepare Database & Run RSpec` ステップで以下のエラーで停止：
  ```text
  /home/runner/work/_temp/62f6a263-53fb-41a5-842b-6b97addfbce0.sh: line 1: bin/rails: Permission denied
  Error: Process completed with exit code 126.
  ```

#### 原因調査コマンドと出力ログ
```powershell
git ls-files --stage studio-web/bin cfn-generator/bin
```
```text
100644 50da5fdf9e8fea705894b93f665421a8cbbf77f9 0	cfn-generator/bin/bundle
100644 de0b30b767fc1cdb1be365b3f84f47d0dbc3b889 0	cfn-generator/bin/docker-entrypoint
100644 efc0377492f7e0ec9f6cedf7b5e1f6119bbbd24e 0	cfn-generator/bin/rails
...
100644 67ef493142a80bed4af20076adc97fe937aeeaeb 0	studio-web/bin/docker-entrypoint
100644 efc0377492f7e0ec9f6cedf7b5e1f6119bbbd24e 0	studio-web/bin/rails
```
* **原因**：Phase 1 で Windows 上からコミットした際、全11個の `bin/*` スクリプトが `100644`（実行権限 `+x` なし）で Git に記録されていた。Windows の Docker Desktop マウントでは自動で実行権限が付くため気づかなかったが、本物の Linux である GitHub Actions（`ubuntu-latest`）が本番デプロイ前にこの不備（`bin/docker-entrypoint` も本番で動かなくなる問題）を見事に炙り出してくれた。

#### 解決コマンド（Git インデックスへの実行権限 `+x` 付与）
```powershell
# 全11個の bin スクリプトに Linux 実行権限 (100755) を付与
git update-index --chmod=+x `
  cfn-generator/bin/bundle cfn-generator/bin/docker-entrypoint cfn-generator/bin/rails cfn-generator/bin/rake cfn-generator/bin/setup `
  studio-web/bin/bundle studio-web/bin/docker-entrypoint studio-web/bin/importmap studio-web/bin/rails studio-web/bin/rake studio-web/bin/setup

# すべて 100755 に変わったことを確認してコミット
git ls-files --stage studio-web/bin cfn-generator/bin
git commit -m "fix: add executable permission (+x) to bin scripts for Linux CI and runtime"
```
* SourceTree からこの1コミットを追加プッシュしたところ、PR #1 の CI が自動再実行され、今度は両サービスのテスト・マルチステージビルド・Trivy スキャンまですべて **オールグリーン（`SUCCESS`）** となった！（PR のため GHCR Push ステップのみ設計通りスキップ）

---

### 6.3 完走確認：PR #1 の `main` マージと GHCR への本番コンテナ自動納品

GitHub 画面で PR #1 の **`Merge pull request`** を実行すると、`push (main)` トリガーで本番公開パイプライン（Run ID: `53089889040`）が起動した。

#### パイプライン追跡とローカルブランチ整理コマンド
```powershell
# GitHub CLI で main パイプラインの完走をリアルタイム監視
gh run watch 53089889040 -R Fumi-Tomy/aws-arch-studio --exit-status

# ローカルリポジトリを main に戻してマージ結果を反映し、作業ブランチを削除
git checkout main
git pull origin main
git branch -d feat/phase2-ci-cd
git fetch --prune
```

#### 実際の完走ログ
```text
✓ main CI/CD Pipeline · 53089889040
JOBS
✓ studio-web: Lint, SAST & RSpec in 1m6s
✓ cfn-generator: Lint, SAST & RSpec in 44s
✓ Container Build, Trivy & GHCR (studio-web) in 2m37s
  ✓ Build production multi-stage image
  ✓ Run Trivy container vulnerability & secret scan
  ✓ Log in to GitHub Container Registry (GHCR)
  ✓ Push verified image tags to GHCR
✓ Container Build, Trivy & GHCR (cfn-generator) in 2m38s
  ✓ Build production multi-stage image
  ✓ Run Trivy container vulnerability & secret scan
  ✓ Log in to GitHub Container Registry (GHCR)
  ✓ Push verified image tags to GHCR
```
* GitHub リポジトリ右側の **「Packages」** 欄に `aws-arch-studio/studio-web` と `aws-arch-studio/cfn-generator` が自動公開され、不変タグ `:sha-9a2f4e1` と `:latest` が格納された（この `:sha-9a2f4e1` イメージがそのまま Phase 3 の Kubernetes クラスタへデプロイされて稼働した！）。
