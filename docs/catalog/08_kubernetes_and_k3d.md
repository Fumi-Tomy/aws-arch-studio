# カテゴリ 08 深掘り解説：ローカル Kubernetes（`k3d`）と K8s マニフェスト設計

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**ローカル Kubernetes（`k3d`）**」と「**Kubernetes マニフェスト群**」を単体で深く理解するための専門解説ノートである。実際に実行したコマンドと実験ログは [Phase 3 実践・実験再現ログ](../experiments/phase3_k8s_and_gitops_experiments.md) と紐づいている。

---

## 1. なぜ Docker Compose だけでなく Kubernetes（K8s）を使うのか？（Why）

Phase 1 で使った **Docker Compose** と、Phase 3 で導入した **Kubernetes（K8s）** は、どちらも「複数のコンテナを動かすツール」に見えるが、目的と仕組みが根本から異なる。

| 比較軸 | Docker Compose（Phase 1） | Kubernetes（Phase 3） |
| :--- | :--- | :--- |
| **主戦場** | 個人の開発用 PC（1台のマシン内） | 本番環境・複数サーバークラスタ（AWS EKS / GKE 等） |
| **指示の出し方** | 「この3つを起動しろ」という一括起動に近い | **「常にこの理想状態を維持し続けろ」という宣言的制御** |
| **コンテナ故障時** | 基本は再起動のみ（ホスト障害には対応不可） | **Self-Healing**：別ノードへの自動再配置・Liveness 監視で自動復旧 |
| **バージョン更新** | コンテナ再作成時に数秒の瞬断が起きやすい | **RollingUpdate + ReadinessProbe + preStop** で無停止入れ替え |
| **設定と秘密情報** | `.env` や `compose.yaml` に直書きしがち | `ConfigMap` と `Secret` をコンテナから分離して動的注入 |

### Kubernetes の心臓部「Reconciliation Loop（調停ループ）」
Kubernetes はエアコンの「設定温度 24℃」と同じ仕組みで動いている。
人間が「`studio-web` の Pod を **2台** 動かしておいて！」という理想の状態（Desired State）を YAML で提出すると、K8s のコントロールプレーンが24時間休まず **「現在の台数（Actual State）と理想の台数（Desired State）に差はないか？」** を見張り続け、1台壊れたら2秒で1台足し、3台に増えすぎたら1台減らすループを回し続ける。これを **Reconciliation Loop（調停ループ）** と呼ぶ。

---

## 2. `k3d`（k3s in Docker）の仕組みと `k8s/k3d-cluster.yaml`

本物の Kubernetes クラスタを自分の PC にそのまま構築するとメモリを大量に消費するが、CNCF 公式の軽量 Kubernetes ディストリビューションである **`k3s`** を Docker コンテナの中に閉じ込めて複数ノード構成を再現するのが **`k3d`** だ。

### 2.1 クラスタ内部のネットワークと4種類の基盤部品
`k8s/k3d-cluster.yaml` で `servers: 1`, `agents: 2` を指定して起動すると、Docker ネットワーク内に以下の構造が生まれる：

```mermaid
flowchart TB
    Browser["Windows ブラウザ<br/>http://localhost:8080"] --> ServerLB["k3d-serverlb コンテナ<br/>(ポート 8080 -> 80 中継)"]

    subgraph K3dCluster["k3d クラスタ (aws-arch-studio)"]
        Server0["server-0 (Control Plane)<br/>API Server / Scheduler / Controller"]
        Agent0["agent-0 (Worker Node 1)"]
        Agent1["agent-1 (Worker Node 2)"]

        ServerLB --> Traefik["Traefik Ingress Controller<br/>(ALB 役: URL/Host で振り分け)"]
        CoreDNS["CoreDNS (クラスタ内専用 Route 53)"]
        LocalPath["Local Path Provisioner (動的 EBS 割り当て係)"]
        Metrics["Metrics Server (CPU/メモリ計測係)"]
    end
```

* **`server-0`（コントロールプレーン）**：`kubectl` からの命令を受け取る API サーバーや、どのワーカーノードに Pod を置くか決めるスケジューラが動く司令塔（AWS EKS では AWS 側がマネージドで隠してくれている部分）。
* **`agent-0` / `agent-1`（ワーカーノード）**：実際にアプリの Pod を動かす作業員サーバー（AWS EKS でいう EC2 ワーカーノード）。
* **最初から `kube-system` に入っている4つの標準部品**：
  1. **`CoreDNS`**：Service 名（`http://cfn-generator:3001` や `postgres`）をクラスタ内部 IP に名前解決する内部 DNS。
  2. **`Traefik`**：`Ingress` マニフェストを読み取って HTTP ルーティングを行う標準 Ingress Controller（ALB 役）。
  3. **`Local Path Provisioner`**：`PersistentVolumeClaim`（ディスク要求）を見つけると、自動で永続領域を切り出して Pod にマウントしてくれる動的ストレージ供給係。
  4. **`Metrics Server`**：`kubectl top nodes/pods` やオートスケーリングで使う CPU・メモリ使用量を収集する。

---

## 3. 本プロジェクトで使った全8種類の K8s マニフェスト徹底図解

`k8s/base/` 配下に作成したファイル群が、それぞれどう連携しているかを1枚の図で俯瞰しよう。

```mermaid
flowchart LR
    Ext["ブラウザ<br/>localhost:8080"] --> Ing["Ingress<br/>(07-ingress.yaml)"]
    Ing --> SvcWeb["Service: studio-web<br/>(:3000 ClusterIP)"]
    SvcWeb --> PodWeb1["Pod: studio-web #1<br/>(agent-0)"]
    SvcWeb --> PodWeb2["Pod: studio-web #2<br/>(agent-1)"]

    PodWeb1 & PodWeb2 -- "HTTP" --> SvcGen["Service: cfn-generator<br/>(:3001 ClusterIP)"]
    SvcGen --> PodGen1["Pod: cfn-generator #1"]
    SvcGen --> PodGen2["Pod: cfn-generator #2"]

    PodWeb1 & PodWeb2 -- "SQL" --> SvcDB["Service: postgres<br/>(:5432 ClusterIP)"]
    SvcDB --> PodDB["StatefulSet: postgres-0"]
    PodDB --- PVC[("PVC: 1Gi 永続ディスク")]

    Job["Job: studio-web-db-migrate<br/>(04-db-migrate-job.yaml)"] -. "起動時に1回だけ<br/>db:prepare 実行" .-> SvcDB
    CM["ConfigMap (01)"] & Sec["Secret (02)"] -. "環境変数注入" .-> PodWeb1 & PodWeb2 & PodGen1 & PodGen2 & Job
```

### ① `Namespace`（`00-namespace.yaml`）— AWS でいう専用 VPC / 環境枠
クラスタの中を論理的な部屋に区切るリソース。アプリ本体は `aws-arch-studio`、GitOps 管理基盤は `argocd`、Phase 4 で入れる監視基盤は `monitoring` のように部屋を分けることで、名前の衝突を防ぎ、部屋単位で権限やリソース上限を管理できる。

### ② `ConfigMap`（`01-configmap.yaml`）と `Secret`（`02-secret.yaml`）
コンテナイメージの中に設定値を焼き込んでしまうと、環境（開発・ステージング・本番）ごとに別々のイメージをビルドしなければならなくなる。
* **`ConfigMap`**：`DB_HOST`、`CFN_GENERATOR_URL`、`PIDFILE="/tmp/server.pid"` などの非機密設定を外出しする（AWS SSM Parameter Store 相当）。
* **`Secret`**：`DB_PASSWORD` や本番 Rails の署名鍵 `SECRET_KEY_BASE` などの機密値を分離管理する（AWS Secrets Manager 相当）。

### ③ `StatefulSet` ＋ `volumeClaimTemplates`（`03-postgres.yaml`）
Web アプリ（ステートレス）とデータベース（ステートフル）では、K8s での扱い方がまったく違う！
* **`Deployment`（Web / API 向け）**：Pod は使い捨ての家畜（Cattle）扱い。名前も `studio-web-7945674f66-r75c7` のように毎回ランダムで、どの Pod が消えても構わない。
* **`StatefulSet`（DB 向け）**：Pod に **`postgres-0` という不変の通し番号** を与え、専用の永続ディスク請求書（`PersistentVolumeClaim`: `postgres-data-postgres-0`）を1対1で紐づける。Pod が強制削除されて生まれ変わっても、必ず同じ `postgres-data-postgres-0` ディスクを再接続するためデータが消えない！

### ④ `Job` ＋ `initContainers`（`04-db-migrate-job.yaml`）
`Deployment` は「プロセスが終了したら異常とみなして無限に再起動させる」常駐サービス用リソースだが、DB マイグレーション（`bin/rails db:prepare`）は「1回走って正常終了（Exit Code 0）したら終わり」のバッチ処理だ。
* そこでワンショット実行専用の **`Job`** リソースを使う。
* さらに **`initContainers`（初期化コンテナ）** を使い、本編の `db:prepare` が走る前に Ruby の `TCPSocket` で `postgres:5432` が開くまで待機させることで、初回一括デプロイ時の起動順序問題をスマートに解決している。

### ⑤ `Deployment`（`05-cfn-generator.yaml`, `06-studio-web.yaml`）の無停止3種の神器
本番の Kubernetes 運用で「絶対にサービスを止めない」ために、両 Deployment には以下の3点セットを組み込んでいる：

1. **`readinessProbe` と `livenessProbe` の使い分け（エンドポイント `/up`）**
   * **`readinessProbe`（接客準備チェック）**：失敗しても Pod は殺さないが、`Service` の転送先リストから一時的に外す。起動直後で Rails の初期化が終わっていない Pod にユーザー通信が流れ込むのを防ぐ。
   * **`livenessProbe`（生存チェック）**：失敗が3回続くと「プロセスがフリーズした」と判断し、K8s がコンテナを強制再起動して自己修復する。
2. **`RollingUpdate` 戦略（`maxSurge: 1`, `maxUnavailable: 0`）**
   * `maxUnavailable: 0`＝「現在動いている2台のうち、準備完了前に減らしてよい台数は **0台**（絶対に2台維持せよ）」。
   * `maxSurge: 1`＝「更新中は一時的に **+1台（合計3台）** まで増やしてよい」。
   * だから新しいイメージが壊れていた場合（Step 3 実験③）、3台目が `readinessProbe` を通過できないため古い2台が1台も消されず、本番障害を未然に食い止められる！
3. **`lifecycle.preStop`（`sleep 5`）**
   * Pod 削除時に `Service` / `Traefik` からの登録解除が伝播しきるまで5秒間待ってから Puma に `SIGTERM` を送ることで、切り替え瞬間の通信取りこぼしを防ぐ（AWS ALB の Deregistration Delay と同じ考え方）。

### ⑥ `Service` と `Ingress`（`07-ingress.yaml`）— 内部通信と外部公開の境界線
* **`Service` (`type: ClusterIP`)**：Pod は再起動のたびに IP アドレスが変わる（例：`10.42.0.8` → `10.42.0.10`）。その手前に変わらない固定 IP と内部 DNS 名（`studio-web`, `cfn-generator`, `postgres`）を提供し、健康な Pod だけに負荷分散するのが `Service` だ。
* **`Ingress`**：`ClusterIP` はクラスタ内部からしかアクセスできない（AWS の Private Subnet と同じ）。外部ユーザーに公開したい `studio-web` だけを `Ingress` に登録することで、`cfn-generator` や `postgres` を外部から完全に隔離したセキュアな3層構造を実現している。
