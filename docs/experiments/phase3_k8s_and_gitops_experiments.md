# Phase 3 実践・実験再現ログ：ローカル Kubernetes（`k3d`）構築・運用実験・Argo CD GitOps

| 項目 | 内容 |
| :--- | :--- |
| **対象フェーズ** | **Phase 3：ローカル Kubernetes 運用と Argo CD による GitOps（宣言的運用）** |
| **紐づく統合ノート** | [LEARNING_NOTEBOOK.md（第4章：Phase 3 徹底解説）](../LEARNING_NOTEBOOK.md#4-phase-3-徹底解説ローカル-kubernetesk3dと-argo-cd-による-gitops-宣言的運用) |
| **紐づく技術カタログ** | [08_ローカルKubernetes（k3d）とK8sマニフェスト設計](../catalog/08_kubernetes_and_k3d.md) / [09_KustomizeとArgo CDによるPull型GitOps](../catalog/09_gitops_argocd_kustomize.md) |
| **対象ブランチ** | `feat/phase3-k8s-gitops` → `main` |

このドキュメントは、Phase 3 の中で実施した**すべての環境構築・ファイル作成／編集・コマンド操作・トラブルシュート・運用実験の過程と実際の出力ログ**を時系列でそのまま記録した再現ノートである。「裏でどんなコマンドを叩いて何が起きたのか」を後から振り返ったり、自分の手で同じ実験をもう一度試したいときにそのまま手順書として使える。

---

## 目次

1. [操作記録 1（Step 1）：`k3d` の導入と 3ノード K8s クラスタ構築](#1-操作記録-1step-1k3d-の導入と-3ノード-k8s-クラスタ構築)
2. [操作記録 2（Step 2）：K8s マニフェスト作成・初回デプロイと `CrashLoopBackOff` トラブルシュート](#2-操作記録-2step-2k8s-マニフェスト作成初回デプロイと-crashloopbackoff-トラブルシュート)
3. [実験記録 3-1（Step 3 実験①）：Pod 強制削除による自己修復（Self-Healing）と永続データ生存確認](#3-実験記録-3-1step-3-実験pod-強制削除による自己修復self-healingと永続データ生存確認)
4. [実験記録 3-2（Step 3 実験②）：連続アクセス中の無停止ローリングアップデートと `preStop` 改善](#4-実験記録-3-2step-3-実験連続アクセス中の無停止ローリングアップデートと-prestop-改善)
5. [実験記録 3-3（Step 3 実験③）：壊れたイメージ投入時の防波堤と即時ロールバック](#5-実験記録-3-3step-3-実験壊れたイメージ投入時の防波堤と即時ロールバック)
6. [操作＆実験記録 4（Step 4）：Argo CD 導入・手動ドリフト自動修復（`selfHeal`）・`git push` 自動デプロイ](#6-操作実験記録-4step-4argo-cd-導入手動ドリフト自動修復selfhealgit-push-自動デプロイ)

---

## 1. 操作記録 1（Step 1）：`k3d` の導入と 3ノード K8s クラスタ構築

### 1.1 目的
Docker Desktop 上に軽量 Kubernetes（`k3s`）の 3ノード構成クラスタ（コントロールプレーン 1台 ＋ ワーカーノード 2台）をコード定義（IaC）で構築し、ホスト側の `localhost:8080` からクラスタ内 Ingress（Traefik）へ通信を通す。

### 1.2 新規用意したファイル
* **`k8s/k3d-cluster.yaml`**
  * `servers: 1`, `agents: 2` で計3台の仮想 K8s ノードを定義。
  * `ports` で Windows 側の `8080:80` と `8443:443` を `loadbalancer`（`k3d-serverlb`）へマッピング（Docker Compose の `3000` 番と競合させない設計）。

### 1.3 実行したコマンド（Windows PowerShell）
```powershell
# 1. Phase 3 作業ブランチの作成
git checkout -b feat/phase3-k8s-gitops

# 2. winget で k3d (v5.9.0) をインストール
winget install --id k3d.k3d --exact --accept-package-agreements --accept-source-agreements

# 3. 設計図ファイルから K8s クラスタを一発構築
k3d cluster create --config k8s/k3d-cluster.yaml

# 4. 起動したノードと裏側の Docker コンテナを確認
kubectl get nodes -o wide
docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Ports}}"
kubectl get pods -n kube-system
```

### 1.4 実際の出力ログと起きた変化
```text
INFO[0000] Using config file k8s/k3d-cluster.yaml (k3d.io/v1alpha5#simple)
INFO[0000] Created network 'k3d-aws-arch-studio'
...
INFO[0035] Cluster 'aws-arch-studio' created successfully!

NAME                           STATUS   ROLES           AGE   VERSION        INTERNAL-IP
k3d-aws-arch-studio-agent-0    Ready    <none>          13s   v1.35.5+k3s1   172.20.0.5
k3d-aws-arch-studio-agent-1    Ready    <none>          13s   v1.35.5+k3s1   172.20.0.4
k3d-aws-arch-studio-server-0   Ready    control-plane   16s   v1.35.5+k3s1   172.20.0.3
```
* `~/.kube/config` の接続先（Current Context）が自動的に `k3d-aws-arch-studio` に切り替わり、`kube-system` 空間内で `coredns`・`traefik`・`local-path-provisioner`・`metrics-server` の4つの基盤コンポーネントが自動起動した。

---

## 2. 操作記録 2（Step 2）：K8s マニフェスト作成・初回デプロイと `CrashLoopBackOff` トラブルシュート

### 2.1 目的
Phase 1 の `compose.yaml` で動かしていた3サービスを Kubernetes の宣言的マニフェスト群に分解し、Phase 2 で GHCR に公開した本番マルチステージイメージ（`:sha-9a2f4e1`）を使ってクラスタ上で稼働させる。

### 2.2 新規用意したファイル一覧（`k8s/base/`）

| ファイルパス | K8s リソース種類 | 設定した内容の要点 |
| :--- | :--- | :--- |
| `k8s/base/00-namespace.yaml` | `Namespace` | 専用空間 `aws-arch-studio` を定義 |
| `k8s/base/01-configmap.yaml` | `ConfigMap` | `DB_HOST=postgres`, `CFN_GENERATOR_URL=http://cfn-generator:3001`, `RAILS_FORCE_SSL=false`, `RAILS_SERVE_STATIC_FILES=true` |
| `k8s/base/02-secret.yaml` | `Secret` | `POSTGRES_PASSWORD`, `DB_PASSWORD`, 本番 Rails 必須の `SECRET_KEY_BASE` |
| `k8s/base/03-postgres.yaml` | `StatefulSet` + `Service` | `postgres:16-alpine`（1台）＋ `volumeClaimTemplates` による 1Gi 永続ディスク要求 |
| `k8s/base/04-db-migrate-job.yaml` | `Job` | `initContainers` で DB ポート開通を待ってから `./bin/rails db:prepare` を1回実行（Argo CD `PreSync` フック付き） |
| `k8s/base/05-cfn-generator.yaml` | `Deployment` + `Service` | 2台構成、非root (`UID 1000`)、`/up` への Readiness/Liveness Probe、`ClusterIP` (3001番) |
| `k8s/base/06-studio-web.yaml` | `Deployment` + `Service` | 2台構成、非root (`UID 1000`)、`/up` への Readiness/Liveness Probe、`ClusterIP` (3000番) |
| `k8s/base/07-ingress.yaml` | `Ingress` | Traefik 経由で `path: /` を `studio-web:3000` へルーティング |
| `k8s/base/kustomization.yaml` | `Kustomization` | 上記8ファイルを束ね、両イメージのタグを `newTag: sha-9a2f4e1` に一括固定 |

### 2.3 初回デプロイコマンドと発生した `CrashLoopBackOff`
```powershell
# Kustomize を使って k8s/base 配下のマニフェストを一括適用
kubectl apply -k k8s/base

# Pod の起動状態を確認
kubectl get pods -n aws-arch-studio -o wide
```

**初回実行時の出力（問題発生）：**
```text
NAME                             READY   STATUS             RESTARTS      AGE
cfn-generator-7f96599c64-85nd6   0/1     CrashLoopBackOff   4 (57s ago)   2m47s
cfn-generator-7f96599c64-zqbqn   0/1     CrashLoopBackOff   4 (43s ago)   2m47s
postgres-0                       1/1     Running            0             2m47s
studio-web-7bb97b944f-7j865      0/1     CrashLoopBackOff   4 (42s ago)   2m47s
studio-web-7bb97b944f-mqr5d      0/1     CrashLoopBackOff   4 (41s ago)   2m47s
studio-web-db-migrate-l98hj      0/1     Completed          0             2m47s
```
`postgres-0` とマイグレーション `Job`（`studio-web-db-migrate`）は一発で成功したが、アプリ2種類の Pod が起動直後に落ちるループ（`CrashLoopBackOff`）に入った。

### 2.4 原因調査コマンドとエラーログ
```powershell
kubectl logs deployment/cfn-generator -n aws-arch-studio
```
**実際のログ出力：**
```text
Puma starting in single mode...
* Environment: production
* Listening on http://[::]:3001
bundler: failed to load command: puma (/usr/local/bundle/ruby/3.3.0/bin/puma)
.../puma/launcher.rb:346:in `write': No such file or directory @ rb_sysopen - tmp/pids/server.pid (Errno::ENOENT)
```
* **原因**：Web Pod 起動時の自動マイグレーションを避けるため、起動引数を `./bin/rails server` から `bundle exec puma -C config/puma.rb` に変更していた。`bin/rails server` は裏で `tmp/pids` フォルダを自動作成するが、Puma 直接起動ではフォルダを作らないため、`config/puma.rb` のデフォルト `PIDFILE`（`tmp/pids/server.pid`）の書き込み先フォルダが存在せず終了していた。

### 2.5 編集したファイルと解決コマンド
* **編集したファイル**：`k8s/base/01-configmap.yaml`
  * `data:` に `PIDFILE: "/tmp/server.pid"` を追記（コンテナイメージの再ビルドなしで環境変数のみで解決！）。

```powershell
# ConfigMap を更新し、両 Deployment をローリング再起動
kubectl apply -f k8s/base/01-configmap.yaml
kubectl rollout restart deployment/cfn-generator deployment/studio-web -n aws-arch-studio
kubectl rollout status deployment/cfn-generator -n aws-arch-studio
kubectl rollout status deployment/studio-web -n aws-arch-studio
kubectl get pods -n aws-arch-studio -o wide
```

**修正後の出力ログ：**
```text
deployment "cfn-generator" successfully rolled out
deployment "studio-web" successfully rolled out

NAME                             READY   STATUS      RESTARTS   AGE     IP          NODE
cfn-generator-7c6f549556-d4w8m   1/1     Running     0          37s     10.42.2.6   k3d-aws-arch-studio-server-0
cfn-generator-7c6f549556-hg7f9   1/1     Running     0          44s     10.42.1.7   k3d-aws-arch-studio-agent-1
postgres-0                       1/1     Running     0          3m57s   10.42.0.8   k3d-aws-arch-studio-agent-0
studio-web-5d6566ddfc-58f6b      1/1     Running     0          37s     10.42.1.8   k3d-aws-arch-studio-agent-1
studio-web-5d6566ddfc-szl2n      1/1     Running     0          44s     10.42.0.9   k3d-aws-arch-studio-agent-0
studio-web-db-migrate-l98hj      0/1     Completed   0          3m57s   10.42.0.5   k3d-aws-arch-studio-agent-0
```
* その後、`http://localhost:8080` からプリセット `web_3tier_safe`（`PrimaryRDS` を含む構成）を生成して POST し、`studio-web` → `cfn-generator` → `postgres` の本番モード連携と DB 保存が正常動作することを確認した。

---

## 3. 実験記録 3-1（Step 3 実験①）：Pod 強制削除による自己修復（Self-Healing）と永続データ生存確認

### 3.1 実験の目的
稼働中の `studio-web` Pod 1台と、データベースである `postgres-0` Pod を同時に強制削除（障害発生を模擬）し、Kubernetes が自動で代替 Pod を立ち上げ直すこと（Self-Healing）と、`StatefulSet` + `PVC` によって DB 内の保存データが消えずに引き継がれることを実証する。

### 3.2 実際に実行したコマンド（再現手順）
手元でもう一度試すときは、`kubectl get pods -n aws-arch-studio` で現在の `studio-web-xxxx` の Pod 名を1つ確認して置き換えるだけで再現できる。

```powershell
# 1. 削除前の Pod 一覧と稼働ノード・IP を確認
kubectl get pods -n aws-arch-studio -o wide

# 2. studio-web の片方の Pod と、DB の postgres-0 Pod を同時に強制削除！
kubectl delete pod studio-web-5d6566ddfc-58f6b postgres-0 -n aws-arch-studio --wait=false

# 3. 削除から2秒後の状態を観察（即座に新 Pod が生成される瞬間）
Start-Sleep -Seconds 2
kubectl get pods -n aws-arch-studio -o wide

# 4. 復旧完了まで待機（約8秒）
kubectl rollout status statefulset/postgres -n aws-arch-studio --timeout=60s
kubectl rollout status deployment/studio-web -n aws-arch-studio --timeout=60s

# 5. ブラウザ（または HTTP リクエスト）で保存済みデータが残っているか確認
$r = Invoke-WebRequest -Uri "http://localhost:8080/" -UseBasicParsing
Write-Output "HTTP Status: $($r.StatusCode) | Saved Architecture (PrimaryRDS) Still Exists: $($r.Content.Contains('PrimaryRDS'))"
```

### 3.3 実際の出力ログと観察結果
```text
=== [Deleting 1 studio-web Pod & postgres-0 Pod] ===
pod "studio-web-5d6566ddfc-58f6b" deleted from aws-arch-studio namespace
pod "postgres-0" deleted from aws-arch-studio namespace

=== [2 Seconds After Delete: Self-Healing in Action!] ===
NAME                             READY   STATUS      RESTARTS   AGE   IP           NODE
postgres-0                       0/1     Running     0          2s    10.42.0.10   k3d-aws-arch-studio-agent-0
studio-web-5d6566ddfc-99rdn      0/1     Running     0          2s    10.42.1.9    k3d-aws-arch-studio-agent-1
studio-web-5d6566ddfc-szl2n      1/1     Running     0          19h   10.42.0.9    k3d-aws-arch-studio-agent-0

=== [After Recovery (8s)] ===
postgres-0                       1/1     Running     0          8s    10.42.0.10   k3d-aws-arch-studio-agent-0
studio-web-5d6566ddfc-99rdn      1/1     Running     0          8s    10.42.1.9    k3d-aws-arch-studio-agent-1
Retry HTTP Status: 200 | Saved Architecture (PrimaryRDS) Still Exists: True
```

### 3.4 この実験から得られた学び
1. **Deployment と StatefulSet の違い**：`studio-web` は新しいランダム名（`-58f6b` → `-99rdn`）で作り直された一方、DB の `StatefulSet` は同じ固定名 `postgres-0` で再作成され、既存の 1Gi 永続ボリューム（`pvc-9581f8db...`）をそのまま再マウントしたためデータが完全に残った。
2. **DB フェイルオーバー直後のコネクションプール挙動**：`postgres-0` の Pod IP が `10.42.0.8` → `10.42.0.10` に変わった直後の最初の1リクエストだけは、生き残っていた `studio-web-...-szl2n` が古い切断済み DB コネクションを握っていたため `500` が返り、直後のリクエストから ActiveRecord が自動再接続して `200 OK` に復帰した。

---

## 4. 実験記録 3-2（Step 3 実験②）：連続アクセス中の無停止ローリングアップデートと `preStop` 改善

### 4.1 実験の目的
`http://localhost:8080/up` に 150ミリ秒間隔で80回連続アクセスを送り続けながら `studio-web` をローリングアップデートし、サービス停止なしで Pod が入れ替わるか計測する。

### 4.2 実行したコマンド（再現手順）
```powershell
# バックグラウンドで 150ms 間隔×80回（約12秒間）HTTP アクセスを打ち続けるジョブを起動
$probeJob = Start-Job -ScriptBlock {
  $res = @{ ok = 0; ng = 0 }
  1..80 | ForEach-Object {
    try {
      $r = Invoke-WebRequest -Uri "http://localhost:8080/up" -UseBasicParsing -TimeoutSec 2
      if ($r.StatusCode -eq 200) { $res.ok++ } else { $res.ng++ }
    } catch { $res.ng++ }
    Start-Sleep -Milliseconds 150
  }
  return $res
}

# アクセス中にローリング再起動を実行！
Start-Sleep -Milliseconds 300
kubectl rollout restart deployment/studio-web -n aws-arch-studio
kubectl rollout status deployment/studio-web -n aws-arch-studio --timeout=60s

# 集計結果を表示
$probeResult = Receive-Job $probeJob -Wait -AutoRemoveJob
Write-Output "200 OK: $($probeResult.ok), Errors: $($probeResult.ng)"
```

### 4.3 1回目の結果（`preStop` なし）とファイル編集による改善
* **1回目（`preStop` 設定前）の出力**：
  ```text
  Continuous HTTP Probe during Rolling Update -> 200 OK: 77, Errors: 3
  ```
* **なぜ 3回だけエラーが出たのか？**
  古い Pod を終了するとき、Kubernetes は「① Traefik（ロードバランサー）の転送先リストからその Pod を外す処理」と「② コンテナ内の Puma に `SIGTERM`（終了命令）を送る処理」を**非同期で同時に**開始する。そのため、Traefik 側のリスト更新が完了するまでの約0.5秒間に、すでに店じまいした Puma へリクエストが転送されてしまう瞬間が発生した。
* **実施したファイル編集**：
  `k8s/base/05-cfn-generator.yaml` と `k8s/base/06-studio-web.yaml` のコンテナ定義に、以下の **`lifecycle.preStop` フック**を追加した。
  ```yaml
  lifecycle:
    preStop:
      exec:
        command: ["sleep", "5"]
  ```
  これにより、Pod が `Terminating`（転送対象外）になってから5秒間は Puma が稼働したまま残り、Traefik からの切り離しが完了した後に `SIGTERM` が送られるようになった（AWS ALB の Deregistration Delay と同じ役割）。
* **2回目（`preStop` 追加後）の出力**：
  ```text
  After preStop hook -> 200 OK: 79, Errors: 1
  ```
  （※残りの1回はクライアント側の既存 TCP Keep-Alive 切断分のみとなり、新規ルーティングによる取りこぼしが解消された！）

---

## 5. 実験記録 3-3（Step 3 実験③）：壊れたイメージ投入時の防波堤と即時ロールバック

### 5.1 実験の目的
誤って存在しない（または起動失敗する）コンテナイメージタグをデプロイしてしまった際、Kubernetes が本番障害（サイト停止）を防ぎ抜く様子と、`kubectl rollout undo` による即時切り戻しを確認する。

### 5.2 実際に実行したコマンド（再現手順）
```powershell
# 1. わざと存在しない壊れたイメージタグ (broken-v999) へ更新を指示
kubectl set image deployment/studio-web studio-web=ghcr.io/fumi-tomy/aws-arch-studio/studio-web:broken-v999 -n aws-arch-studio

# 2. 6秒待ってから Pod 一覧と Web 画面の死活を確認
Start-Sleep -Seconds 6
kubectl get pods -n aws-arch-studio -l app=studio-web -o wide
(Invoke-WebRequest -Uri "http://localhost:8080/" -UseBasicParsing).StatusCode

# 3. ロールアウト履歴を確認し、正常だったリビジョンへ即時ロールバック！
kubectl rollout history deployment/studio-web -n aws-arch-studio
kubectl rollout undo deployment/studio-web -n aws-arch-studio
kubectl rollout status deployment/studio-web -n aws-arch-studio --timeout=60s
kubectl get pods -n aws-arch-studio -l app=studio-web -o wide
```

### 5.3 実際の出力ログと重要な発見
```text
NAME                          READY   STATUS         RESTARTS   AGE   NODE
studio-web-56494dfd44-z22r8   0/1     ErrImagePull   0          6s    k3d-aws-arch-studio-agent-1
studio-web-7865b6cd94-fpktd   1/1     Running        0          30s   k3d-aws-arch-studio-agent-0
studio-web-7865b6cd94-vh4f8   1/1     Running        0          23s   k3d-aws-arch-studio-server-0

App HTTP Status WHILE broken deployment is stuck: 200

Warning: resource deployments/studio-web was previously managed with 'kubectl apply'. Rolling back will not update the kubectl.kubernetes.io/last-applied-configuration annotation, which may cause unexpected behavior on future 'kubectl apply' operations. Consider using 'kubectl apply' with your previous configuration file instead.
deployment.apps/studio-web rolled back
deployment "studio-web" successfully rolled out
```
1. **防波堤の仕組み**：`maxSurge: 1, maxUnavailable: 0` と `readinessProbe`（`/up`）の組み合わせにより、3台目として作られた新 Pod（`-z22r8`）が `ErrImagePull` でコケた時点でロールアウトが自動停止し、**現行の正常な2台は1台も停止されず HTTP `200 OK` を維持し続けた**。
2. **なぜ Step 4 の GitOps へ進む必要があるのかの伏線**：`kubectl rollout undo` 実行時に Kubernetes 自身が出した `Warning` の通り、手元の CLI から命令的にロールバックすると「Git 上の YAML ファイル」と「クラスタの実態」がズレてしまう（設定ドリフト）。これを根本解決するのが次の **Argo CD（GitOps）** である。

---

## 6. 操作＆実験記録 4（Step 4）：Argo CD 導入・手動ドリフト自動修復（`selfHeal`）・`git push` 自動デプロイ

### 6.1 新規用意したファイル（`k8s/argocd/`）
1. **`k8s/argocd/argocd-ingress.yaml`**
   * `argocd-cmd-params-cm` ConfigMap で `server.insecure: "true"` を設定（Traefik HTTP 配下でのリダイレクトループ防止）。
   * Traefik `Ingress` で `host: argocd.localhost` を `argocd-server:80` へ接続し、アプリ画面（`http://localhost:8080`）と Argo CD 画面（`http://argocd.localhost:8080`）を同じ 8080 番ポートで共存公開。
2. **`k8s/argocd/application.yaml`**
   * GitHub リポジトリ `https://github.com/Fumi-Tomy/aws-arch-studio.git` の `k8s/base` ディレクトリを監視し、`aws-arch-studio` Namespace へ `automated`（`prune: true`, `selfHeal: true`）で自動同期する宣言的定義。

### 6.2 Argo CD 導入コマンドとログイン手順
```powershell
# 1. argocd 専用 Namespace 作成と公式安定版マニフェストの適用
#    (CRD の巨大アノテーション制限を回避するため --server-side を付与するのがコツ！)
kubectl create namespace argocd
kubectl apply -n argocd --server-side -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

# 2. Web UI 公開用の ConfigMap & Ingress を適用して argocd-server を再起動
kubectl apply --server-side --force-conflicts -f k8s/argocd/argocd-ingress.yaml
kubectl rollout restart deployment/argocd-server -n argocd
kubectl wait --for=condition=available deployment --all -n argocd --timeout=180s

# 3. ブラウザ (http://argocd.localhost:8080) ログイン用の初期 admin パスワード確認コマンド
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}')))

# 4. マニフェスト一式を GitHub へ Push し、Argo CD に Application を登録
git add k8s/
git commit -m "feat(k8s): add k3d cluster config, Kustomize base manifests, and Argo CD GitOps setup"
git push -u origin feat/phase3-k8s-gitops
kubectl apply -f k8s/argocd/application.yaml
```

### 6.3 GitOps 実験 A：誰かが手動で台数を変えたときの自動修復（`selfHeal`）

**実行したコマンド（ブラウザで `http://argocd.localhost:8080` を開いたまま試すとリアルタイムで画面が動く！）：**
```powershell
# わざと手動コマンドで studio-web を 2台 -> 1台 に減らす（設定ドリフトの発生！）
kubectl scale deployment/studio-web --replicas=1 -n aws-arch-studio

# 直後（1秒後）と8秒後の状態を観察
Start-Sleep -Seconds 1
kubectl get deployment studio-web -n aws-arch-studio
Start-Sleep -Seconds 8
kubectl get deployment studio-web -n aws-arch-studio
kubectl get pods -n aws-arch-studio -l app=studio-web
```

**実際の出力ログ：**
```text
deployment.apps/studio-web scaled
--- Immediately after manual scale ---
NAME         READY   UP-TO-DATE   AVAILABLE   AGE
studio-web   1/2     2            1           19h

--- 8 seconds later: Argo CD selfHeal restores replicas=2 from Git! ---
NAME         READY   UP-TO-DATE   AVAILABLE   AGE
studio-web   2/2     2            2           19h
NAME                          READY   STATUS    RESTARTS   AGE
studio-web-7945674f66-v9fff   1/1     Running   0          9s
studio-web-7945674f66-vw6dn   1/1     Running   0          19m
```
* 手動で `replicas=1` に減らした **1秒未満** で Argo CD が Git 上の `06-studio-web.yaml`（`replicas: 2`）との不一致を検知して目標台数を `2` に引き戻し、8秒後には新しい Pod（`-v9fff`）が `Running` になって `Synced` & `Healthy` に自動復帰した！

### 6.4 GitOps 実験 B：`kubectl apply` を一切使わず、`git push` だけで自動デプロイ

* **編集したファイル**：`k8s/base/01-configmap.yaml`
  * `DEPLOYED_VIA: "argocd-gitops"` の1行を追加。

**実行したコマンド：**
```powershell
# 1. Push 前のクラスタ内 ConfigMap を確認（空文字）
kubectl get configmap studio-config -n aws-arch-studio -o jsonpath='{.data.DEPLOYED_VIA}'

# 2. Git にコミットして GitHub へ Push（kubectl apply は一切実行しない！）
git add k8s/base/01-configmap.yaml
git commit -m "feat(gitops): verify Argo CD auto-sync via ConfigMap update"
git push

# 3. デフォルト3分間隔のポーリングを即時チェックさせるリフレッシュ合図（任意・待てば自動で走る）
kubectl annotate application aws-arch-studio -n argocd argocd.argoproj.io/refresh=normal --overwrite

# 4. PreSync フック（DBマイグレーション Job）完了後、クラスタ内の ConfigMap を再確認！
Start-Sleep -Seconds 15
kubectl get jobs -n aws-arch-studio
kubectl get configmap studio-config -n aws-arch-studio -o jsonpath='{.data.DEPLOYED_VIA}'
kubectl get application aws-arch-studio -n argocd -o wide
```

**実際の出力ログ：**
```text
Before Git Push -> DEPLOYED_VIA: ''
...
NAME                    STATUS     COMPLETIONS   DURATION   AGE
studio-web-db-migrate   Complete   1/1           5s         22s

DEPLOYED_VIA in cluster ConfigMap: 'argocd-gitops'
NAME              SYNC STATUS   HEALTH STATUS   REVISION                                   PROJECT
aws-arch-studio   Synced        Healthy         4cea482d24c883e9dc6e38ce1f6ec6dc672e4388   default
```
* `git push` だけで Argo CD がコミット `4cea482` を取り込み、① `04-db-migrate-job.yaml` に仕込んだ `argocd.argoproj.io/hook: PreSync` に従ってまず DB マイグレーション `Job` を5秒で実行・完了確認し、② 続けて `ConfigMap` の変更をクラスタへ自動反映するところまで完全に自動化された！
