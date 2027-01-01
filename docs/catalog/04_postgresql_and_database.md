# カテゴリ 04 深掘り解説：PostgreSQL 16・ActiveRecord・マイグレーション運用

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**データベース**」カテゴリを単体で深く理解するための専門解説ノートである。

---

## 1. そもそも何のための技術？（Why）

Web コンテナ（`studio-web`）は、デプロイやスケールアウトのたびに何度でも作り直される「使い捨て（エフェメラル）」の存在だ。もしコンテナの中のファイルにデータを保存してしまうと、コンテナを作り直した瞬間にすべてのデータが消えてしまう。

そこで、作成したアーキテクチャ構成や診断履歴を安全に永続保存するために、世界中で最も信頼されているオープンソースのリレーショナルデータベース **PostgreSQL（バージョン 16）** を独立したコンテナとして動かしている。

> [!NOTE]
> **マイクロサービスの鉄則「Database per Service」**
> このプロジェクトでは `postgres` に接続するのは `studio-web` だけであり、`cfn-generator` は DB に一切触らない。複数サービスが同じ DB テーブルを直接奪い合うと密結合になって独立デプロイができなくなるため、サービスごとに責務とデータを明確に切り分けている。

---

## 2. どこで接続設定しているの？（`studio-web/config/database.yml`）

Rails が「どこの PostgreSQL に、どのユーザー名とパスワードで繋ぐか」を決めているのが `studio-web/config/database.yml` だ。

```yaml
default: &default
  adapter: postgresql
  encoding: unicode
  pool: <%= ENV.fetch("RAILS_MAX_THREADS") { 5 } %>
  host: <%= ENV.fetch("DB_HOST") { "postgres" } %>
  port: <%= ENV.fetch("DB_PORT") { 5432 } %>
  username: <%= ENV.fetch("DB_USER") { "postgres" } %>
  password: <%= ENV.fetch("DB_PASSWORD") { "password" } %>
```

### なぜパスワードやホスト名を直接書かずに `ENV.fetch(...)` にしているの？
クラウドネイティブアプリの設計原則（**Twelve-Factor App**）に「接続先や認証情報はコードに埋め込まず、**環境変数（Environment Variables）** で外から注入せよ」というルールがあるからだ。

このおかげで、`database.yml` を1文字も書き換えることなく、場面ごとに接続先が自動で切り替わる：
1. **ローカル開発（`compose.yaml`）**：`DB_HOST=postgres`（隣の `postgres` コンテナ）の `studio_web_development` DB に繋がる。
2. **GitHub Actions CI（`ci.yml`）**：`DB_HOST=127.0.0.1`（テスト用使い捨て `services: postgres`）の `studio_web_test` DB に繋がる。
3. **Phase 3 の Kubernetes**：K8s の `ConfigMap` と `Secret` から環境変数を注入するだけで、本番用の `studio_web_production` DB に安全に繋がる！

---

## 3. マイグレーションと `schema.rb` の仕組み（テーブル設計のコード管理）

データベースにテーブルを作るとき、手作業で `CREATE TABLE ...` の SQL を打ってしまうと、「誰の環境にどのカラムがあるのか」が分からなくなってしまう。Rails ではテーブル設計の変更履歴もすべて Ruby コードで管理する。

### 参照される2つのファイル

1. **変更履歴（設計図）：`studio-web/db/migrate/20261227110601_create_architectures.rb`**
   「`architectures` テーブルを作り、`name`（文字列）、`canvas_data`（JSONB）、`cfn_yaml`（長文テキスト）、`guardrail_passed`（真偽値）、`guardrail_warnings`（JSONB）のカラムを持たせる」という手順書。ファイル名の先頭の数字は作成日時（タイムスタンプ）になっており、複数人で開発しても必ず順番通りに適用される。
2. **現在の完成図：`studio-web/db/schema.rb`**
   マイグレーションを実行した結果、「今現在のテーブル構造はどうなっているか」が自動出力されるスナップショットファイル。GitHub Actions の CI でまっさらなテスト用 DB を立ち上げたときは、過去のマイグレーションを1個ずつ流すのではなく、この `schema.rb` を一発で読み込んで高速にテーブルを再現する。

### 魔法のコマンド `bin/rails db:prepare` とは？
`compose.yaml` の起動コマンドや、本番用の `studio-web/bin/docker-entrypoint`、さらに `ci.yml` のテスト前準備で毎回登場する **`bin/rails db:prepare`** は超便利コマンドだ：
* **まだ DB が存在しないとき** → DB を新規作成し、`schema.rb` から全テーブルを一気に作る。
* **すでに DB が存在するとき** → 未適用の新しいマイグレーションがあれば差分だけを実行し、すでに最新なら何もしない（データも消えない！）。

---

## 4. PostgreSQL の武器 `jsonb` カラムの活用ポイント

`architectures` テーブルでは、キャンバスの構成データ `canvas_data` と警告リスト `guardrail_warnings` に PostgreSQL 特有の **`jsonb`（バイナリ JSON）型** を採用している。

* **なぜ普通のテーブル分割ではなく `jsonb` にしたの？**
  AWS 構成キャンバスのデータ（VPC 設定や、種類ごとにプロパティが違う EC2 / RDS / SNS / SQS アイコンの配列、Phase 5 でどんどん増えるアイコン情報）は階層構造のツリーデータだ。`jsonb` 型を使うと、Ruby の Hash や配列をそのまま高速・安全に PostgreSQL に格納でき、将来 AWS サービスの種類を増やしても毎回テーブル設計を作り直す必要がない！
* **コード上の注意点（`studio-web/app/models/architecture.rb`）**：
  Ruby コード上では `:vpc` のようなシンボルキーで書いても、PostgreSQL の `jsonb` に保存して取り出すと `"vpc"` という文字列キーに変わる。そのため `Architecture#normalized_canvas` メソッドの中で `.with_indifferent_access`（文字列キーでもシンボルキーでも同じようにアクセスできるようにする Rails の便利機能）を通すことで、バグを防いでいる。
