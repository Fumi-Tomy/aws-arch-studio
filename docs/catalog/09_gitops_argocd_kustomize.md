# カテゴリ 09 深掘り解説：Kustomize と Argo CD による Pull 型 GitOps

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**マニフェスト構成管理（Kustomize）**」と「**GitOps 自動同期（Argo CD）**」を単体で深く理解するための専門解説ノートである。実際に実行したコマンドと自動同期・自動修復の実験ログは [Phase 3 実践・実験再現ログ](../experiments/phase3_k8s_and_gitops_experiments.md#6-操作実験記録-4step-4argo-cd-導入手動ドリフト自動修復selfhealgit-push-自動デプロイ) と紐づいている。

---

## 1. 従来の「Push 型 CI/CD」と何が違うの？「Pull 型 GitOps」の革命（Why）

これまで一般的な CI/CD といえば、GitHub Actions などの外部 CI サーバーがビルド後に `kubectl apply` コマンドをクラスタへ向かって叩く **「Push 型デプロイ」** が多かった。しかしクラウドネイティブ開発（Platform Engineering）では、**Argo CD** を使った **「Pull 型 GitOps」** が現在の主流になっている。

```mermaid
flowchart TB
    subgraph Old["従来の Push 型 CD (外から kubectl apply)"]
        CI1["GitHub Actions"] -- "強い K8s 管理者認証情報を保持して<br/>外から kubectl apply を実行" --> K8s1["Kubernetes クラスタ"]
        Human1["運用者"] -- "緊急時に手元から kubectl edit / undo<br/>--> Git のコードと実態がズレる！" --> K8s1
    end

    subgraph New["Phase 3 で構築した Pull 型 GitOps (Argo CD)"]
        CI2["GitHub Actions (Phase 2)"] -- "コンテナを検査して<br/>倉庫へ納品するだけ" --> GHCR[("GHCR")]
        Dev["開発者 / PR マージ"] -- "YAML (タグ等) を更新" --> Git[("GitHub リポジトリ<br/>Single Source of Truth")]
        subgraph K8s2["Kubernetes クラスタ"]
            Argo["Argo CD"] -- "1. Git を常時監視 (Pull)" --> Git
            Argo -- "2. 差分を自動反映 ＆ 手動変更も自動修復" --> Pods["aws-arch-studio Pods"]
            Pods -- "3. 指定タグのイメージを取得" --> GHCR
        end
    end
```

### Pull 型 GitOps が優れている3つの理由
1. **セキュリティが圧倒的に高い**：外部の CI（GitHub Actions）に本番 K8s クラスタの管理者キー（`kubeconfig`）を渡す必要がないし、クラスタの API サーバーをインターネットへ公開しなくても、クラスタ内部の Argo CD から外向き（HTTPS）に GitHub を読みに行くだけで完結する。
2. **設定ドリフト（設計図と実態のズレ）が絶対に起きない**：誰かが手元から `kubectl scale` や `kubectl edit` で勝手にクラスタを書き換えても、Argo CD が数秒で検知して **Git リポジトリの状態へ強制的に戻す（`selfHeal`）**。
3. **監査とロールバックが Git の履歴だけで完結する**：「いつ・誰が・どのバージョンを本番に出したか」がすべて Git のコミット履歴と PR に残り、障害時の切り戻しも `git revert` してマージするだけで安全・確実に実行できる。

---

## 2. Kustomize（`k8s/base/kustomization.yaml`）の役割

Kubernetes のマニフェストが増えてくると、8個も9個もある YAML ファイルを1つずつ `kubectl apply -f` するのは大変だし、新しいコミットのイメージタグ（`sha-xxxxxxx`）へ更新するときに複数の Deployment ファイルを書き換えるのはミスのもとになる。

そこで活躍するのが、`kubectl` に標準内蔵（`kubectl apply -k`）されており Argo CD もネイティブ対応している **`Kustomize`** だ！

### `k8s/base/kustomization.yaml` がやっている2つの仕事
```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

namespace: aws-arch-studio

resources:
  - 00-namespace.yaml
  - 01-configmap.yaml
  # ... (全マニフェストの目録)

images:
  - name: ghcr.io/fumi-tomy/aws-arch-studio/cfn-generator
    newTag: sha-9a2f4e1
  - name: ghcr.io/fumi-tomy/aws-arch-studio/studio-web
    newTag: sha-9a2f4e1
```
1. **マニフェストの束ね役（`resources:`）**：どの YAML ファイルをデプロイ対象にするかを目録として一元管理する。
2. **イメージタグの一括差し替え（`images:`）**：`04-db-migrate-job.yaml` や `06-studio-web.yaml` の本体側にはタグなしの `image: ghcr.io/fumi-tomy/aws-arch-studio/studio-web` とだけ書いておき、`kustomization.yaml` の `newTag` を1箇所書き換えるだけで、Web 用 Deployment と DB マイグレーション Job の両方のイメージタグが一括で同じ `sha-xxxxxxx` に揃う！
   * **なぜ `:latest` を使わないの？** もし YAML に `:latest` と書いてしまうと、新しいイメージが GHCR に Push されても **Git 上の YAML 文字列が1文字も変わらない** ため、Git を監視している Argo CD は「変更なし」と判断してしまうし、「1つ前のバージョンに戻す」こともできない。だから Phase 2 の CI で作った不変タグ `:sha-xxxxxxx` と Kustomize の組み合わせが GitOps の黄金パターンなのだ！
   * （さらに実務で環境が増えたときは、`k8s/overlays/staging/` と `k8s/overlays/production/` を作って「本番だけ `replicas: 4` に上書きする」といった差分管理もテンプレート構文なしの純粋な YAML で実現できる！）

---

## 3. Argo CD の構造と `k8s/argocd/application.yaml` 完全読解

### 3.1 `argocd` Namespace で動いている主なコンポーネント
`install.yaml` を適用したとき、`argocd` 空間に立ち上がった主要な役者は次の3つだ：
* **`argocd-repo-server`**：GitHub リポジトリをクローンし、`kustomization.yaml` を展開して最終的な K8s YAML を組み立てる係。
* **`argocd-application-controller`**：`repo-server` が組み立てた「Git 上の理想の YAML」と、「今クラスタで動いている実態」を常時比較し、ズレがあれば同期（Sync）や自動修復（Self-Heal）を実行する心臓部。
* **`argocd-server`**：私たちがブラウザ（`http://argocd.localhost:8080`）で見た Web ダッシュボードと API を提供する窓口。

### 3.2 `k8s/argocd/application.yaml` の各設定項目
Argo CD に対する「監視・同期の契約書」が Custom Resource（CRD）である **`Application`** マニフェストだ。

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: aws-arch-studio
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/Fumi-Tomy/aws-arch-studio.git
    targetRevision: main
    path: k8s/base
  destination:
    server: https://kubernetes.default.svc
    namespace: aws-arch-studio
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

* **`source`（どこを見張るか）**：GitHub リポジトリ URL、監視ブランチ（`targetRevision: main`）、そして Kustomize マニフェストが置かれたフォルダ（`path: k8s/base`）を指定する。Argo CD は `kustomization.yaml` を見つけると自動で Kustomize ビルドを実行してくれる。
* **`destination`（どこへ反映するか）**：`https://kubernetes.default.svc`（Argo CD 自身が動いているこのクラスタ内部）の `aws-arch-studio` Namespace を指定。
* **`syncPolicy.automated`（自動化の2大スイッチ）**：
  * **`prune: true`（刈り込み）**：Git から削除した YAML のリソースを、クラスタ上からも自動で削除する（これを `false` にするとゴミリソースが残り続ける）。
  * **`selfHeal: true`（ドリフト自動修復）**：人間が `kubectl` でクラスタを直接いじったとき、自動で Git の定義通りに書き戻す（Step 4 の実験 A で1秒未満で `replicas: 1 -> 2` に戻してくれた機能！）。

---

## 4. `PreSync` フックによる DB マイグレーション連携（プロの設計！）

通常の Kubernetes `Job` は「一度作成すると中身（イメージタグ等）を上書き変更できない（Immutable）」という制約があるため、何も工夫せずに GitOps で `Job` を管理すると、2回目のデプロイ時にエラーで詰まってしまう。

そこで `k8s/base/04-db-migrate-job.yaml` に入れたのが、Argo CD の **Resource Hook（リソースフック）** アノテーションだ！

```yaml
metadata:
  name: studio-web-db-migrate
  annotations:
    argocd.argoproj.io/hook: PreSync
    argocd.argoproj.io/hook-delete-policy: BeforeHookCreation
```

1. **`BeforeHookCreation`**：新しい同期が始まる直前に、前回の完了済みマイグレーション Job を自動でお掃除（削除）してから新しい Job を作るため、Immutable エラーが絶対に起きない。
2. **`PreSync`**：新しいバージョンの `studio-web` Pod をローリングアップデートする**前**に、まずこのマイグレーション Job を走らせ、**Job が `Complete`（成功）したことを確かめてからアプリ本体の更新へ進む**（もしマイグレーションが失敗したらアプリの更新をストップして事故を防ぐ！）。

---

## 5. 実務の本番 GitOps における Secret 管理はどうするの？

今回のローカル学習環境では、構造を分かりやすく学ぶためにダミー値の `02-secret.yaml` を Git に置いたが、**実際の業務（パブリック／社内 Git リポジトリ）では、生のパスワードや `SECRET_KEY_BASE` を書いた `Secret` YAML をそのまま Git にコミットしてはいけない！**

実務の AWS × Kubernetes（EKS）＋ Argo CD 環境では、以下のいずれかの方式を採用するのが業界標準だ：

1. **External Secrets Operator（ESO）＋ AWS Secrets Manager（一番人気の王道）**
   * 本物のパスワードは **AWS Secrets Manager**（または SSM Parameter Store SecureString）に保管する。
   * Git リポジトリには「AWS Secrets Manager の `prod/aws-arch-studio/db` というキー名から値を取ってこい」という**参照ポインタ（`ExternalSecret` YAML・秘密値は一切含まない！）**だけをコミットする。
   * クラスタ内の ESO が AWS から秘密値を安全に取得し、クラスタ内部で本物の `Secret` リソースを自動生成する。
2. **Bitnami Sealed Secrets / SOPS**
   * クラスタ内のコントローラーだけが復号できる公開鍵で `Secret` を暗号化（`SealedSecret`）し、暗号文だけを Git にコミットする方式。
