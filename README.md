# AWS Architecture Studio

Platform Engineering（PFE）の実践学習プロジェクトとして開発・運用する、AWSアーキテクチャ学習＆CloudFormationセルフサービス生成アプリケーション。

## コンセプト
* **AWSアーキテクチャ図鑑（Golden Path）**: 定番のAWS構成パターンをビジュアルキャンバス上で解説
* **構成キャンバス ＆ CloudFormation生成**: アイコンを組み合わせて構成を作成し、セキュリティガードレール診断とCloudFormation（YAML）出力を実行
* **クラウドネイティブ基盤実践**: Docker Compose / GitHub Actions / Trivy / GHCR / k3d (Kubernetes) / Argo CD (GitOps) / Prometheus + Loki + Grafana (Observability) を段階的に構築

## ドキュメント
* 全体ロードマップ・アーキテクチャ設計書: [ROADMAP.md](./ROADMAP.md)
* 技術解説・実践学習ノートブック (Gemini / NotebookLM 連携用): [docs/LEARNING_NOTEBOOK.md](./docs/LEARNING_NOTEBOOK.md)
* カテゴリ別・個別深掘り技術カタログ: [docs/catalog/](./docs/catalog/)
* Phase 別・操作＆実験再現ログ:
  * Phase 2 (CI/CD / マルチステージ Docker / DevSecOps): [docs/experiments/phase2_ci_cd_and_devsecops_experiments.md](./docs/experiments/phase2_ci_cd_and_devsecops_experiments.md)
  * Phase 3 (Kubernetes / k3d / Argo CD GitOps): [docs/experiments/phase3_k8s_and_gitops_experiments.md](./docs/experiments/phase3_k8s_and_gitops_experiments.md)
