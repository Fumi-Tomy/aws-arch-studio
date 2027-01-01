---
description: 学習重視の開発進行ルール・2層学習ドキュメント更新・Googleドライブ自動同期規約
---

# プロジェクト進行・学習サポート規約

このワークスペースは Platform Engineering（PFE）および Ruby on Rails / クラウドネイティブ技術の実践学習プロジェクトである。すべての会話において以下のルールを遵守すること。

## 1. 1つずつ納得しながら進める丁寧な解説
- 完成品を一方的に作って終わらせず、新しく登場する技術・ツール・設定ファイルについて「**何のために使うのか（Why）**」「**どこで設定しているのか（Where）**」「**どのファイルを参照して何をチェック／実行しているのか（What & How）**」を初歩から噛み砕いて説明しながら進めること。

## 2. 各 Phase 完了時の「2層学習ドキュメント」必須更新
各 Phase（Phase 3, Phase 4, Phase 5...）の作業が完了した際、または重要な新技術を導入した際は、必ず以下の2種類の学習資料を更新・追加すること。

1. **時系列・一連の流れで振り返る統合ノートブック（`docs/LEARNING_NOTEBOOK.md`）**
   - その Phase で行った一連の作業フロー、登場した技術カタログ、設定ファイルの役割、発生した課題と解決プロセスを章として追記する。
2. **技術カタログのカテゴリ別・個別深掘り解説資料（`docs/catalog/XX_<category>.md`）**
   - 新しい技術カテゴリ（例：Kubernetes / `k3d`、GitOps / Argo CD、Observability / Prometheus・Loki・Grafana 等）が登場したら `docs/catalog/` 配下に個別の専門解説ノートを新規作成する。既存カテゴリ（Rails や CI/CD 等）に重要な変更が入った場合は該当カタログファイルも更新する。

## 3. Google ドライブ（`PFE Notebook`）への自動同期（NotebookLM 連携用）
ローカルの `docs/LEARNING_NOTEBOOK.md` および `docs/catalog/*.md` を更新・追加した際は、`gdrive` スキル（CLI）を使用して必ず Google ドライブの **`PFE Notebook` フォルダ（Folder ID: `1BJbCTk48GKk_ZowAsS7FW4ZkxRNMbkSz`）** へ自動同期すること。

- **同期マッピング台帳**: `docs/gdrive_sync.json` を参照すること。
- **既存ファイルの更新時**: NotebookLM 側のソースリンク（ファイルID）を壊さないよう、削除＆再作成ではなく必ず **`gdrive mutate update <file_id> <local_path>`** でインプレース更新すること。
- **新規カタログファイルの追加時**: NotebookLM が Google ドキュメントとして取り込めるよう **`gdrive mutate upload <local_path> --parent 1BJbCTk48GKk_ZowAsS7FW4ZkxRNMbkSz --mime-type "application/vnd.google-apps.document"`** でアップロードし、`gdrive mutate rename` で分かりやすい日本語タイトルを設定したうえで、発行された `file_id` を `docs/gdrive_sync.json` に追記すること。
