# カテゴリ 02 深掘り解説：Docker・マルチステージビルド・Docker Compose

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**コンテナ基盤**」カテゴリを単体で深く理解するための専門解説ノートである。マルチステージ `Dockerfile` 編集とイメージサイズ半減検証の実際のコマンド・出力ログは [Phase 2 実践・実験再現ログ](../experiments/phase2_ci_cd_and_devsecops_experiments.md) と紐づいている。

---

## 1. そもそも何のための技術？（Why）

従来の開発では「自分の Windows に Ruby 3.3 を入れて、PostgreSQL 16 を入れて、C 言語のビルドツールを入れて……」と手作業で環境を作っていたため、「A さんの PC では動くのに B さんの PC や本番サーバーでは動かない」という問題が頻発していた。

**Docker** は「OS の最小限のファイル群 ＋ 言語ランタイム（Ruby） ＋ ライブラリ（Gem） ＋ アプリのコード」を **コンテナイメージ** という1つの規格化された箱に丸ごとパッケージングする技術だ。これにより、Windows の開発機でも、GitHub Actions のテスト機でも、Phase 3 の Kubernetes 上でも **100% 同じ環境** でアプリを動かせる。

---

## 2. このプロジェクトにある3種類の設定ファイル

| ファイル名 | いつ使う？ | 役割 |
| :--- | :--- | :--- |
| `studio-web/Dockerfile.dev`<br/>`cfn-generator/Dockerfile.dev` | ローカル開発時（Phase 1〜） | コード変更が即反映され、RSpec や RuboCop 等の開発ツールが全部入った開発専用箱の設計図 |
| `studio-web/Dockerfile`<br/>`cfn-generator/Dockerfile` | CI ビルド・本番配信時（Phase 2〜） | 余計な工具やテストツールを削ぎ落とし、サイズを半減・高セキュリティ化した出荷用箱の設計図 |
| `compose.yaml` | ローカル開発時（Phase 1〜） | `postgres`・`cfn-generator`・`studio-web` の3コンテナを仮想ネットワークで繋いで一括起動する指揮者 |
| `.dockerignore`（各サービス内） | `docker build` 実行時 | `log/` や `tmp/`、`master.key` などの不要・危険ファイルがイメージ内にコピーされるのを防ぐ門番 |

---

## 3. 開発用 `Dockerfile.dev` とレイヤーキャッシュの仕組み

`studio-web/Dockerfile.dev` の重要ポイントを見てみよう：

```dockerfile
FROM ruby:3.3-slim
RUN apt-get update -qq && apt-get install --no-install-recommends -y \
      build-essential pkg-config libpq-dev libyaml-dev git curl && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*
WORKDIR /app
COPY Gemfile Gemfile.lock ./
RUN bundle install
COPY . .
```

### なぜ `COPY . .` より先に `COPY Gemfile Gemfile.lock ./` を書くの？
Docker は `Dockerfile` の1行ごとに「レイヤー（層）」というスナップショットを作り、**「前回ビルドしたときから1文字も変わっていない行は、再実行せずにキャッシュを0.1秒で再利用する」** という賢い仕組みを持っている。
もし最初に `COPY . .`（全コードコピー）を書いてしまうと、画面の HTML を1文字直しただけでも「ファイルが変わった！」と判定され、毎回何十秒もかかる `bundle install` が最初からやり直しになってしまう。先に `Gemfile` だけをコピーして `bundle install` しておくことで、`Gemfile` が変わらない限りキャッシュが効いて爆速でビルドが終わるのだ。

---

## 4. 本番用マルチステージ `Dockerfile` の徹底解剖（Phase 2 の主役）

Phase 2 で磨き上げた `studio-web/Dockerfile` と `cfn-generator/Dockerfile` では **マルチステージビルド** を使っている。

### 4.1 なぜ1ステージ（`Dockerfile.dev` と同じ作り方）じゃダメなの？
Ruby の Gem（`pg` や `psych`、`nokogiri` など）をインストールするときには C 言語コンパイラ（`build-essential` = `gcc`, `make` 等）が必要になる。しかし、**一度 Gem のビルドが終わってしまえば、アプリを動かす（実行する）ときにコンパイラは一切不要** だ。
コンパイラやテスト用 Gem を残したまま出荷すると：
* イメージサイズが **約 1.02GB** に肥大化し、配布やスケーリングが遅くなる。
* 万が一の侵入時に、コンテナ内の `gcc` や `git`、リモートデバッガ（`rdbg`）を攻撃者に悪用される。
* 入っているパッケージが多いほど、脆弱性（CVE）が見つかる確率が跳ね上がる。

### 4.2 マルチステージビルドの3段階フロー

`studio-web/Dockerfile` の中身を3つのステージに分けて追いかけてみよう：

1. **`base` ステージ（共通の土台）**
   ```dockerfile
   ARG RUBY_VERSION=3.3.14
   FROM registry.docker.com/library/ruby:$RUBY_VERSION-slim AS base
   WORKDIR /rails
   ENV RAILS_ENV="production" \
       BUNDLE_DEPLOYMENT="1" \
       BUNDLE_PATH="/usr/local/bundle" \
       BUNDLE_WITHOUT="development:test" \
       PORT="3000"
   ```
   * `BUNDLE_WITHOUT="development:test"`：`rspec-rails`、`rubocop`、`brakeman`、`web-console` などの開発・テスト専用 Gem をインストール対象から除外する。
   * `BUNDLE_DEPLOYMENT="1"`：`Gemfile.lock` に記録されたバージョンと1ミリでもズレたらエラーにする本番用の厳格モード。

2. **`build` ステージ（使い捨ての組立工場）**
   ```dockerfile
   FROM base AS build
   RUN apt-get update -qq && \
       apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config ...
   COPY Gemfile Gemfile.lock ./
   RUN bundle install ...
   COPY . .
   RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile
   ```
   * ここには重い `build-essential`（コンパイラ）や `libpq-dev`（開発用ヘッダファイル）を入れて Gem をビルドし、さらに CSS や JavaScript を本番配信用にまとめる `assets:precompile` を実行する。
   * **ポイント**：この `build` ステージ自体は最終イメージには含まれず、ビルド完了後に丸ごと破棄される！

3. **最終ステージ（軽量・高セキュリティな出荷用コンテナ）**
   ```dockerfile
   FROM base
   RUN apt-get update -qq && \
       apt-get upgrade -y && \
       apt-get install --no-install-recommends -y curl libpq5 && \
       rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/* && \
       gem uninstall -i /usr/local/lib/ruby/gems/3.3.0 -aIx debug

   COPY --from=build /usr/local/bundle /usr/local/bundle
   COPY --from=build /rails /rails

   RUN groupadd --system --gid 1000 rails && \
       useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
       chown -R rails:rails db log storage tmp
   USER 1000:1000
   ```
   * まっさらな `base` からやり直し、OS の最新セキュリティパッチ（`apt-get upgrade -y`）と、PostgreSQL 通信の最小実行部品 `libpq5` と `curl` だけを入れる。
   * Ruby 公式イメージに最初から紛れ込んでいた古いデバッガ `debug`（CRITICAL 脆弱性あり）を `gem uninstall` で物理削除！
   * `COPY --from=build` で、工場（`build` ステージ）で作った完成品の Gem とアプリコードだけを抜き出して積み込む。これによって **1.02GB → 501MB（半分以下！）** を達成した。
   * `USER 1000:1000`：管理者（`root`）ではなく一般ユーザー `rails` に権限を落として起動する。

---

## 5. `compose.yaml` の徹底解剖（3コンテナ連携の仕組み）

ローカル開発で `docker compose up` したときに裏で起きている4つの重要メカニズム：

1. **サービス名による自動 DNS（名前解決）**
   Docker Compose は専用の内蔵ネットワークを作り、サービス名（`postgres`, `cfn-generator`, `studio-web`）をそのまま IP アドレスに変換してくれる。だから `studio-web` に渡す環境変数 `CFN_GENERATOR_URL: http://cfn-generator:3001` や `DB_HOST: postgres` だけで確実に通信できる。
2. **ポートフォワーディング（`ports: "3000:3000"`）**
   左側の `3000` が Windows PC 側のポート、右側の `3000` がコンテナ内部のポート。これにより Windows のブラウザから `http://localhost:3000` でコンテナ内の `studio-web` にアクセスできる。
3. **バインドマウントと名前付きボリュームの使い分け**
   * `./studio-web:/app`（バインドマウント）：Windows 上のソースコードをそのままコンテナ内に見せるため、エディタで保存した瞬間に変更が反映される。
   * `postgres_data:/var/lib/postgresql/data`（名前付きボリューム）：DB の中身を Docker 専用領域に保護し、`docker compose down` しても保存したアーキテクチャ履歴が消えないようにする。
4. **`healthcheck` と `depends_on` による起動順序保証**
   `postgres` に `pg_isready -U postgres` という健康診断（ヘルスチェック）を仕掛け、`studio-web` 側で `condition: service_healthy` を指定することで、「DB がまだ起動途中で Rails が接続エラーで落ちる」というコンテナ開発あるあるの事故を完全に防いでいる。
