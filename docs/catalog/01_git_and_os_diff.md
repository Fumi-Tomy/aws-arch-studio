# カテゴリ 01 深掘り解説：Git ブランチ運用と OS 差分吸収（`.gitattributes` / `.gitignore`）

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**OS差分吸収・バージョン管理**」カテゴリを単体で深く理解するための専門解説ノートである。実際に実行したコマンドとトラブルシュートログは [Phase 2 実践・実験再現ログ](../experiments/phase2_ci_cd_and_devsecops_experiments.md) と紐づいている。

---

## 1. そもそも何のための技術？（Why）

Windows PC の上で開発しながら、実際のアプリアプリケーションは Linux（Docker コンテナや GitHub Actions の Ubuntu サーバー、Kubernetes）の上で動かすのが現代のクラウドネイティブ開発の標準スタイルだ。

このとき最初にぶつかる壁が **「OS による改行コードの違い」** と **「Git に混ぜてはいけないファイルの管理」**、そして **「安全な変更手順（ブランチ運用）」** の3つである。Platform Engineering（PFE）では、開発者が自分の PC 設定に悩まされず、クローンした瞬間から誰の環境でも同じように動くよう、リポジトリ側の設定ファイルでこれらを強制・自動化する。

---

## 2. `.gitattributes` の徹底解剖（改行コード問題の正体）

### 2.1 なぜ改行コードが違うだけでアプリが壊れるの？

テキストファイルで「Enter キー（改行）」を押したとき、目には見えない制御文字が記録されている。

| OS | 改行コードの名前 | 実際の制御文字 | 特徴 |
| :--- | :--- | :--- | :--- |
| **Windows** | `CRLF` | `\r\n`（復帰 ＋ 改行の2文字） | メモ帳や古い Windows ツール、Git for Windows の一部設定が標準で使う |
| **Linux / macOS** | `LF` | `\n`（改行の1文字のみ） | Docker コンテナ内（Debian 等）や GitHub Actions（Ubuntu）の標準 |

もし Linux コンテナの中で動く起動スクリプト（例：`studio-web/bin/rails` や `bin/docker-entrypoint`）の1行目：
```bash
#!/usr/bin/env ruby
```
の末尾に Windows の `\r` が混ざってしまうと、Linux は **「`ruby\r` という名前のプログラムを探そうとして『そんなファイルはない（No such file or directory）』とエラーで異常終了する」** という非常に気づきにくいトラブルを引き起こす。

### 2.2 どこで設定して、どのファイルに効いている？

* **設定ファイルの場所**：リポジトリ最上位の `.gitattributes`
* **影響する範囲**：リポジトリ内のすべてのファイル（Git がファイルをチェックアウト・コミットする瞬間に毎回参照する）

実際の `.gitattributes` の中身を1行ずつ読んでみよう：

```gitattributes
* text=auto eol=lf
*.bat text eol=crlf
*.cmd text eol=crlf
*.ps1 text eol=crlf
```

* **1行目 `* text=auto eol=lf`**：
  すべてのファイル（`*`）について、Git がテキストファイルだと自動判定したもの（画像などのバイナリ以外）は、**Windows 上に取り出すときもコミットするときも強制的に Linux 標準の `LF` に統一する**。これにより Docker でフォルダをマウント（`./studio-web:/app`）しても、Linux コンテナ内に `CRLF` が絶対に混入しない。
* **2〜4行目 `*.bat` / `*.cmd` / `*.ps1`**：
  Windows のコマンドプロンプトや PowerShell で直接動かすスクリプトだけは `LF` だと誤作動することがあるため、例外として Windows 標準の `CRLF` を指定している。

---

## 2.3 もう1つの OS 差分：「Linux の実行権限（`+x` / `100755`）」問題（Phase 2 実体験！）

改行コードと並んで、Windows で作って Linux（GitHub Actions の Ubuntu や Kubernetes）で動かすときに必ず遭遇する第2の壁が **ファイルの実行権限ビット** だ。

* **何が起きたの？**
  Windows（NTFS ファイルシステム）には Linux のような「実行可能フラグ（`rwxr-xr-x` = `755`）」という概念がないため、Windows 上でコミットした `bin/rails` や `bin/docker-entrypoint` が Git 上で **`100644`（読み書きのみ・実行不可）** として記録されていた。
  ローカルの Docker Desktop（Windows）はマウント時に自動で実行権限を補ってくれるため動いていたが、本物の Linux である GitHub Actions（`ubuntu-latest`）上でチェックアウトした瞬間に **`bin/rails: Permission denied`（終了コード 126）** で CI がストップした！
* **どうやって解決したの？**
  Git 自体が持っている権限記録コマンドで、`bin/` 配下の全スクリプトに実行権限（`100755`）を付与してコミットした：
  ```bash
  git update-index --chmod=+x studio-web/bin/* cfn-generator/bin/*
  ```
* **CI が本番障害を未然に防いだ価値**：
  もし CI がこれを検知せずに素通りしていたら、本番イメージ内の `bin/docker-entrypoint` まで実行権限なしのまま GHCR に出荷され、Phase 3 の Kubernetes デプロイ時にコンテナが起動不能になるところだった。「ローカル（Windows）特有の甘えを、本物の Linux 環境である CI で炙り出す」という CI 本来の価値が発揮された瞬間である！

---

## 3. `.gitignore` の徹底解剖（Git に入れないものの門番）

* **設定ファイルの場所**：リポジトリ最上位の `.gitignore`
* **何をしている？**：`git status` や `git add` を実行したとき、ここに書かれたパターンに一致するファイルを Git の追跡対象から自動的に除外する。

このプロジェクトで除外している代表例と、その理由：

| パターン例 | 何のファイル？ | なぜ Git に入れてはいけないの？ |
| :--- | :--- | :--- |
| `**/log/*` | Rails の動作ログ（`development.log` 等） | 動かすたびに書き換わり、個人情報や通信履歴が含まれるため |
| `**/tmp/*` | 一時キャッシュやサーバー起動中印（`server.pid`） | PC ごとの一時状態であり、他人の環境やコンテナ再起動の邪魔になるため |
| `**/config/master.key` / `.env*` | 暗号化解除キーや環境変数ファイル | **秘密情報（シークレット）漏洩事故** を防ぐため（DevSecOps の鉄則！） |

---

## 4. Git ブランチ運用と Pull Request（CI/CD・GitOps への繋がり）

Phase 2 からは、本番の基準となる `main` ブランチに直接コミットするのではなく、**必ず作業用ブランチを切ってから変更し、Pull Request（PR）経由で合流させる運用** を採用している。

### 4.1 なぜ `main` に直接コミットせずブランチを切るの？
1. **壊れたコードが `main` に入らない**：人間がうっかりミスをしても、Pull Request の段階で GitHub Actions（CI）が自動テストとセキュリティ検査を走らせ、赤信号を出してマージ前に食い止めてくれる。
2. **Phase 3（GitOps / Argo CD）の土台になる**：GitOps では「`main` ブランチに書かれている状態＝本番 Kubernetes クラスタのあるべき姿（Single Source of Truth）」として自動同期されるため、Pull Request がそのまま「本番変更の安全な承認ゲート」になる。
3. **後から前工程のドキュメントを追記・修正するときも同じ！**：たとえアプリのコードを触らないドキュメント追加であっても、`main` から作業ブランチを切って PR → マージすることで「いつ・何の資料を足したか」の履歴が綺麗に管理できる。

### 4.2 ブランチ名の付け方ルール（プレフィックスの使い分け）
実務では、ブランチ名の先頭に「何のための作業か」を表す短い英単語（プレフィックス）を付けるのが定番だ。

| プレフィックス | 使う場面 | このプロジェクトでの実例 |
| :--- | :--- | :--- |
| **`feat/...`** | 新しい機能やインフラ基盤を作るとき（Feature） | `feat/phase2-ci-cd`, `feat/phase3-k8s-gitops` |
| **`fix/...`** | バグやエラー、設定ミスを直すとき | `fix/rails-bin-permission` |
| **`docs/...`** | 学習ノート・実験記録・README などの資料を追加・更新するとき | `docs/phase2-experiment-log`, `docs/git-workflow-guide` |
| **`chore/...`** | 動作を変えない雑務・ツール設定や整理をするとき | `chore/cleanup-config` |

---

## 5. 初歩からわかる「ローカルと GitHub の関係」と日常運用の黄金サイクル

Git 運用で一番迷いやすいのが **「自分の PC（ローカル）」と「GitHub（リモート ＝ `origin`）」は別の場所にある2つの保管庫であり、自動では同期されない** という点だ。

### 5.1 なぜ GitHub でマージした後にローカル側でも操作が必要なの？

```mermaid
sequenceDiagram
    participant Work as ローカル PC<br/>(作業ブランチ)
    participant LocalMain as ローカル PC<br/>(main ブランチ)
    participant RemoteFeat as GitHub (origin)<br/>(作業ブランチ)
    participant RemoteMain as GitHub (origin)<br/>(main ブランチ)

    LocalMain->>Work: ① ブランチ作成 (checkout -b)
    Note over Work: ファイル作成・編集・コミット (commit)
    Work->>RemoteFeat: ② プッシュ (push)
    RemoteFeat->>RemoteMain: ③ PR作成 → CI合格 → Merge pull request!
    Note over LocalMain,RemoteMain: この時点では GitHub の main だけが進んでいて、<br/>ローカル PC はまだ作業ブランチにおり local main も古いまま！
    Work->>LocalMain: ④ ローカルを main に切り替え (checkout main)
    RemoteMain->>LocalMain: ⑤ 最新 main を取り込む (pull)
    Note over Work: ⑥ 役目を終えた作業ブランチを削除 (branch -d)
```

図の通り、ブラウザ（GitHub）上で `Merge pull request` を押した時点では、**GitHub 上の `main` だけが新しくなっており、手元の PC はまだ作業ブランチに乗ったまま＆手元の `main` は古いまま** である。
そのため、次の新しい作業を始める前に必ず手元の PC を「最新の `main`」へ追いつかせる（④〜⑥）のが鉄則だ！

---

### 5.2 毎回この通りにやれば迷わない！「黄金の1周サイクル」手順書（SourceTree ＆ コマンド対応表）

| 順番 | やること | SourceTree（GUI）での操作 | ターミナル（CLI）でのコマンド |
| :--- | :--- | :--- | :--- |
| **① 作業開始前** | `main` が最新か確認して、新しい作業ブランチを切る | 左側の `main` をダブルクリック →「プル」で確認 → 上部 **「ブランチ」** ボタンで新規ブランチ作成 | `git checkout main`<br/>`git pull origin main`<br/>`git checkout -b docs/xxx` |
| **② ローカル記録** | ファイルを編集し、変更内容を確認してコミット（PC内にセーブ） | 「ファイルステータス」で差分確認 →「全てステージに上げる」→ メッセージを書いて **「コミット」** | `git status`<br/>`git add -A`<br/>`git commit -m "メッセージ"` |
| **③ GitHub送信** | 作業ブランチを GitHub へ送り出す | 上部 **「プッシュ」** ボタン → 今回の作業ブランチにチェックを入れてプッシュ | `git push -u origin docs/xxx` |
| **④ 検査＆合流** | GitHub 画面で PR を作り、CI 合格を確認して `main` へ合流させる | ブラウザで GitHub を開く → `Compare & pull request` → CI 緑チェック確認 → **`Merge pull request`**（続けて `Delete branch` を押すとリモート側も綺麗になる） | （GitHub Web画面、または `gh pr create` / `gh pr merge`） |
| **⑤ ローカル復帰** | **【忘れない！】** 手元を `main` に戻して、マージ結果を取り込む | 左側の **`main` をダブルクリック**（丸印を `main` に移す）→ 上部 **「プル（Pull）」** を押して OK | `git checkout main`<br/>`git pull origin main` |
| **⑥ お掃除** | 役目を終えた作業ブランチを消してスッキリさせる | 左側の古い作業ブランチを **右クリック →「削除」**（＋「フェッチ」時に「すべてのリモートブランチの整理」にチェック） | `git branch -d docs/xxx`<br/>`git fetch --prune` |

---

## 6. コラム：学習用ドキュメント（`docs/`）を同じ GitHub リポジトリで管理して大丈夫？（Docs as Code）

「`docs/` フォルダは自分の学習・運用記録用でアプリのプログラムではないのに、同じ GitHub リポジトリに入れておいて本番アプリが重くなったりしない？」という疑問に対する答え：

1. **本番コンテナイメージ（GHCR）には 1バイトも混入しない！**
   `.github/workflows/ci.yml` や `docker build` でコンテナを作るとき、ビルド対象フォルダ（コンテキスト）は `./studio-web` と `./cfn-generator` のそれぞれのフォルダ内部だけに限定されている。そのため、リポジトリ直下の `docs/` に何十本ドキュメントを追加しても、本番の Docker イメージや Kubernetes 上の Pod には一切含まれない安心構造になっている。
2. **「Docs as Code」は Platform Engineering の王道プラクティス**
   設計書・技術カタログ・運用実験手順書（Runbook）をアプリやインフラのコードと同じ Git リポジトリでバージョン管理する手法を **Docs as Code** と呼ぶ。「どの Phase のコミットで、どんな設計意図やトラブルシュートがあったか」をコードと同じブランチ・PR 履歴で追跡できるため、実務でも最も推奨される管理スタイルである。
