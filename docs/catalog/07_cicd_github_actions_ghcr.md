# カテゴリ 07 深掘り解説：GitHub Actions（CI/CD）と GHCR（コンテナレジストリ）

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**CI/CD自動化（GitHub Actions）**」と「**イメージ保管庫（GHCR）**」の2つを単体で深く理解するための専門解説ノートである。ワークフロー構築から PR #1・`main` マージ後の GHCR 自動 Push までの実行ログは [Phase 2 実践・実験再現ログ](../experiments/phase2_ci_cd_and_devsecops_experiments.md) と紐づいている。

---

## 1. CI・CD・コンテナレジストリの全体像（Why）

Phase 1 で作ったアプリを、Phase 3 の Kubernetes クラスタへ届けるまでの流れを「工場と倉庫」でイメージしてみよう。

* **CI（Continuous Integration：継続的インテグレーション）**：
  開発者がコードを Push / PR するたびに、自動で「コード規約（RuboCop）→ 防犯設計（Brakeman）→ 動作テスト（RSpec）→ 本番箱詰め（Docker Build）→ 出荷前X線検査（Trivy）」を流す**自動検査ライン**。
* **コンテナレジストリ（GHCR: GitHub Container Registry）**：
  検査に合格したコンテナイメージに製造番号タグ（`:sha-xxxxxxx`）を貼って並べておく**清潔な出荷倉庫**（AWS でいう Amazon ECR の GitHub 公式版）。
* **CD（Continuous Delivery / GitOps）**：
  `main` ブランチへのマージを合図に倉庫（GHCR）まで自動でイメージを納品し（ここまでが Phase 2！）、次の Phase 3 で Kubernetes 内の Argo CD がその倉庫からイメージを取り出して無停止デプロイする。

---

## 2. `.github/workflows/ci.yml` を1ブロックずつ完全読解！

GitHub Actions の設定ファイルは `.github/workflows/ci.yml` の1ファイルにすべて集約されている。上から順番に何をしているか読み解いていこう。

### 2.1 いつ動くの？（`on:` トリガー設定）
```yaml
on:
  push:
    branches: [ "main" ]
  pull_request:
    branches: [ "main" ]
  workflow_dispatch:
```
* **`pull_request`**：作業ブランチ（`feat/phase2-ci-cd` など）から `main` へ向けて PR を作った瞬間、およびその PR に追加コミットを Push するたびに自動実行される。
* **`push` (`main`)**：PR がレビューを通過して `main` ブランチにマージされた瞬間に自動実行される（このときだけ最後の GHCR Push まで走る！）。
* **`workflow_dispatch`**：GitHub の「Actions」タブに「Run workflow」という手動実行ボタンを表示させる設定。実験や再確認をしたいときにいつでも手動で回せる。

---

### 2.2 セキュリティの基本「最小権限の原則」（`permissions:`）
```yaml
permissions:
  contents: read
```
GitHub Actions が動くと、裏で一時的な通行証 **`GITHUB_TOKEN`** が自動発行される。もし最初から全ジョブに強い書き込み権限を与えてしまうと、万が一外部 Action に不具合があったときにリポジトリを書き換えられるリスクがある。
そのため、ファイル全体のデフォルトは **`contents: read`（コードを読むだけ）** に絞っておき、最後のコンテナ公開ジョブにだけ `packages: write`（GHCR への書き込み権限）をピンポイントで付与している。

---

### 2.3 並列テストジョブ（`ci-cfn-generator` と `ci-studio-web`）

2つのジョブは互いに `needs:`（待ち合わせ）を指定していないため、GitHub のクラウド上で**2台の仮想 Ubuntu マシンが同時に立ち上がって並列実行**される。

#### `ci-studio-web` の注目機能：使い捨て DB `services: postgres`
```yaml
    services:
      postgres:
        image: postgres:16-alpine
        env:
          POSTGRES_USER: postgres
          POSTGRES_PASSWORD: password
          POSTGRES_DB: studio_web_test
        ports:
          - "5432:5432"
```
GitHub のテストマシン（`ubuntu-latest`）の横に、このジョブの間だけ `postgres:16-alpine` コンテナを自動で相乗りさせる機能だ。テストが始まる前に `pg_isready` で起動完了を待ち、`bin/rails db:prepare` でテーブルを作って RSpec を走らせ、ジョブが終われば綺麗さっぱり消滅する。

#### `ruby/setup-ruby@v1` と `bundler-cache: true`
`.ruby-version` ファイル（`ruby-3.3.14`）を自動で読み取って正しい Ruby を準備し、さらに **`bundler-cache: true`** の1行だけで「インストールした約100個の Gem を GitHub 上にキャッシュ保存し、2回目以降の CI ではダウンロードを省略して数十秒短縮する」ことまで全自動でやってくれる公式 Action だ。

---

### 2.4 コンテナビルド・Trivy スキャン・GHCR 自動配信ジョブ（`container-build-scan-push`）

ここには Platform Engineering の実践ノウハウが凝縮されている！

1. **品質ゲート `needs: [ ci-cfn-generator, ci-studio-web ]`**
   前の2つのテストジョブが**両方ともオールグリーンで完了したときだけ**、このジョブが始まる。
2. **コピペ不要の `strategy.matrix`**
   ```yaml
   strategy:
     fail-fast: false
     matrix:
       service: [ cfn-generator, studio-web ]
   ```
   `${{ matrix.service }}` の部分が `cfn-generator` と `studio-web` に自動展開され、2サービス分のコンテナビルドと Trivy スキャンがここでも並列に実行される。`fail-fast: false` にしてあるので、片方が失敗してももう片方のスキャン結果までちゃんと最後まで確認できる。
3. **タグとラベルの自動生成（`docker/metadata-action@v5`）**
   * **大文字→小文字の自動変換**：GitHub リポジトリ名は `Fumi-Tomy/aws-arch-studio` と大文字を含むが、Docker のイメージ名規約では大文字が禁止されている。この Action が自動的に `ghcr.io/fumi-tomy/aws-arch-studio/studio-web` のように小文字へ変換してくれる。
   * **2種類のタグ生成**：
     * `sha-xxxxxxx`（Git コミットハッシュ先頭7文字）：「どのコードから作られたイメージか」が100%追跡できる**不変（イミュータブル）タグ**。Phase 3 の Kubernetes マニフェストやロールバックで大活躍する！
     * `latest`：`main` ブランチ（デフォルトブランチ）のときだけ付与される最新印タグ。
   * **リポジトリ自動紐づけ（OCI Labels）**：イメージ内部に `org.opencontainers.image.source` ラベルを自動付与するため、GHCR に Push されたパッケージが自動的に GitHub リポジトリ画面の右サイドバー「Packages」欄に紐づいて表示される！
4. **「未検査イメージは絶対に Push しない」2段構え設計**
   * ビルド時（`docker/build-push-action@v6`）はあえて `load: true` / `push: false` にし、テストマシン内の Docker にだけイメージを出力する（同時に `cache-from / cache-to: type=gha` で Docker レイヤーキャッシュも保存して次回ビルドを高速化！）。
   * 直後にそのイメージを **Trivy** でスキャンする。もし脆弱性があれば `exit-code: "1"` でここでジョブが強制停止する。
   * Trivy に合格し、**かつ `if: github.event_name == 'push' && github.ref == 'refs/heads/main'`（`main` ブランチへの本番反映時）** の場合だけ、`docker/login-action@v3` で GHCR にログインし、検査済みイメージをそのまま `docker push` する！

---

## 3. Pull Request 時と `main` マージ時の動作比較まとめ

これから実際に PR を作ってマージするとき、GitHub Actions がどう動くか答え合わせできるよう表にしておこう：

| ステップ | Pull Request 作成・更新時 | `main` ブランチへのマージ（Push）時 |
| :--- | :---: | :---: |
| `cfn-generator`：RuboCop / Brakeman / RSpec | 実行される | 実行される |
| `studio-web`：RuboCop / Brakeman / RSpec (+Postgres) | 実行される | 実行される |
| 両サービスの本番マルチステージ Docker ビルド | 実行される | 実行される |
| 両サービスの Trivy 脆弱性＆シークレットスキャン | **実行される（PR段階でブロック！）** | 実行される |
| GHCR（`ghcr.io`）へのログイン＆イメージ Push | スキップされる（灰色のスキップ表示） | **実行される（倉庫へ納品完了！）** |
