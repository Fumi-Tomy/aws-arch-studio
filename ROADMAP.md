# Platform Engineering 実践学習ロードマップ ＆ アプリ設計書

## 1. プロジェクトの目的とコンセプト

* **学習ゴール**: インフラエンジニアの強み（AWS / CloudFormationの知見）を活かしつつ、クラウドネイティブな開発・CI/CD・GitOps・Observabilityを一通りローカルPCを中心に実践し、DASA Platform Engineering が掲げる「開発者が迷わず・安全に・素早く価値を届けられる基盤（Internal Developer Platform / Golden Path）を作る力」を身につける。
* **題材アプリ**: **AWS Architecture Studio（仮）**
  * 定番のAWSアーキテクチャ（Golden Path）を図解キャンバス上で学べる図鑑機能と、自分でAWSサービスアイコンを組み合わせてCloudFormation（CFn）テンプレートを自動生成・セキュリティ診断（ガードレールチェック）できるセルフサービス型Webアプリ。
* **開発スタンス**:
  * Ruby on Rails は手元の参考書と照らし合わせながら、MVCやルーティング、テストの仕組みを1つずつ理解して進める。
  * JavaScript / React の複雑なフロントエンド技術は使わず、**Rails標準（ERB + CSS Grid / SVG + 必要最小限のHotwire）** で直感的で見栄えの良いUIを構築する。
  * **「まずは超シンプルな機能で Phase 1〜4 の基盤を一周貫通させる（Walking Skeleton）」** ことを最優先にし、その後にキャンバスUIやCFn生成バリエーションを育てる。

---

## 2. システムアーキテクチャ（複数コンテナ構成）

マイクロサービス的なコンテナ間通信・独立デプロイ・障害切り分けを実践するため、役割の明確な3コンテナ構成とする。

```mermaid
flowchart LR
    User["ブラウザ (開発者)"] --> Web["studio-web (Rails フルスタック)"]
    Web --> DB[("postgres (PostgreSQL)")]
    Web -- "HTTP / JSON (構成データ)" --> Gen["cfn-generator (Rails APIモード)"]
    Gen -- "CFn YAML + ガードレール診断結果" --> Web
```

| コンテナ / サービス名 | 技術スタック | 役割・学習ポイント |
| :--- | :--- | :--- |
| **`studio-web`** | Ruby on Rails 7.1 + PostgreSQLクライアント | 画面表示（ERB / CSS Grid キャンバス）、アーキテクチャ図鑑・作成データのDB保存、Railsの基本（MVC・ActiveRecord・マイグレーション）の理解 |
| **`cfn-generator`** | Ruby on Rails 7.1（APIモード・DBなし） | `studio-web` から構成JSONを受け取り、セキュリティガードレール診断（例：RDSのPublic配置警告など）とCloudFormation YAML生成を行うステートレスAPI |
| **`postgres`** | PostgreSQL（公式イメージ） | `studio-web` 専用の永続化データベース（コンテナ環境でのVolume管理・起動順制御・マイグレーション運用の学習） |

---

## 3. 採用ツール・技術スタック一覧

| カテゴリ | 採用ツール | 選定理由 |
| :--- | :--- | :--- |
| **コンテナ開発環境** | Docker Desktop + Docker Compose | 導入済み環境を活用。コマンド一発でのローカル開発環境構築（DevExの第一歩） |
| **バージョン管理 / リポジトリ** | Git + GitHub (`Fumi-Tomy`) | ソース管理・GitOpsのSingle Source of Truth |
| **CI / セキュリティ / レジストリ** | GitHub Actions + Trivy + GHCR | 自動テスト（RSpec / システムテスト）、脆弱性スキャン、コンテナイメージ自動ビルド＆配信 |
| **ローカルKubernetes** | **k3d** (k3s in Docker) | Docker Desktop上で数秒でクラスタ構築・破棄が可能。リソース消費が軽く反復実験に最適 |
| **CD / GitOps** | **Argo CD** (+ Kustomize または Helm) | Git上のマニフェスト変更を検知してK8sクラスタへ自動同期・無停止更新・ロールバック |
| **Observability（監視・ログ）** | **Prometheus + Loki + Grafana** (Helm導入) | JSON構造化ログの収集、コンテナ間通信メトリクス可視化、疑似エラー発生時の障害調査体験 |

---

## 4. 段階的学習ロードマップ（全5フェーズ）

Geminiでの4フェーズ案をベースに、「まず小さく1周回してからアプリをリッチに育てる」5ステップで構成する。

### Phase 1：コンテナ開発環境の構築と最小2コンテナ連携（DevExの土台）
* **インフラ / PFE課題**:
  * `.gitattributes` 等によるWindows/Linux間の改行コード（LF）統一
  * `Dockerfile` の作成と `compose.yaml` による3コンテナ（`studio-web`, `cfn-generator`, `postgres`）の一発起動
  * 環境変数による接続先切り替えとヘルスチェック設定
* **アプリ開発（Walking Skeleton）**:
  * `studio-web`: トップ画面に「最小VPC構成サンプル」を1つ表示し、ボタンを押すと `cfn-generator` APIを呼び出して結果のCFn YAMLを画面表示する機能＋DBへの1件保存
  * `cfn-generator`: 固定または最小パラメータのJSONを受け取り、正しいCFn YAMLを返す `/api/v1/generate` エンドポイント
  * RSpecによる最小の自動テスト導入

### Phase 2：CIパイプラインとコンテナレジストリ自動化（品質ゲートとDevSecOps）
* **インフラ / PFE課題**:
  * GitHubへのPush / Pull Requestをトリガーに **GitHub Actions** でRSpec・リンターを自動実行
  * **Trivy** によるコンテナイメージ／依存ライブラリの脆弱性スキャン組み込み
  * マルチステージビルドによる本番用軽量イメージの作成と **GHCR（GitHub Container Registry）** への自動Push

### Phase 3：ローカルKubernetes運用とArgo CDによるGitOps（宣言的運用）
* **インフラ / PFE課題**:
  * **k3d** でローカルK8sクラスタを構築
  * K8sマニフェスト（Deployment, Service, ConfigMap, Secret, JobによるDBマイグレーション等）の作成とデプロイ
  * ローリングアップデート（無停止更新）とロールバック、Pod障害時の自己修復の実験
  * **Argo CD** をクラスタに導入し、Gitリポジトリのマニフェスト変更が自動同期されるGitOpsパイプラインを完成させる

### Phase 4：ログ管理と監視（Observabilityの導入）
* **インフラ / PFE課題**:
  * Rails（2コンテナ両方）のログを標準出力（`stdout`）へのJSON構造化ログに整える
  * **Helm** を使ってローカルK8s上に **Prometheus / Loki / Grafana** スタックを導入
  * わざとAPIエラーやレイテンシ遅延を発生させ、Grafanaダッシュボードで2コンテナ間のエラー率やログを追跡する障害対応訓練

### Phase 5：AWS Architecture Studio の本格UI・機能開発（GitOps実運用サイクル）
* **アプリ開発（完成形へ育てる・Phase 1で見えた改修バックログ）**:
  * Phase 1〜4で作ったCI/CD＋GitOps＋監視基盤の上で、実際にブランチ作成 → PR → 自動テスト → Argo CD自動デプロイ（ローリングアップデート）の運用サイクルを回しながらアプリを本格改修する！
  * **1. 画面構成の分離とUX刷新**:
    * **Golden Path カタログ一覧画面**: 定番AWS構成パターンを一覧で探し、解説を読んだり「この構成をキャンバスに読み込む」ことができる図鑑画面
    * **独立したキャンバス編集画面**: まっさらな白紙キャンバスにゼロからアイコンを置いて構成を組むことも、Golden Pathを読み込んで自分用にアレンジすることもできる専用エディタ画面
  * **2. Golden Path カタログ＆テンプレート定義の外出し設計（Catalog as Code）**:
    * パターン数が増えてもコードが肥大化しないよう、Spotify Backstage等のIDPと同様に **YAML / JSON カタログ定義ファイル群（または専用マスタ管理）** として `cfn-generator` / カタログ層に分離・モジュール化する
  * **3. DB保存の役割を「単なる履歴」から「マイ・アーキテクチャ（設計プロジェクト管理）」へ進化**:
    * ボタンを押すたび履歴が増える仮仕様を卒業し、自分がキャンバス上で作成・編集中のアーキテクチャに名前をつけて保存・再開・上書き更新し、ガードレール合否（PASS / WARN）やCFn出力を管理できるワークスペースにする
  * **4. ガードレール診断＆UI自動テストの拡充**:
    * 業務知識を活かした実践的なCFnテンプレート出力・セキュリティ診断ルールの追加と、UI自動テスト（System Spec / Playwright）による画面操作の品質保証
