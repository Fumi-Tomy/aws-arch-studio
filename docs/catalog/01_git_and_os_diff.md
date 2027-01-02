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

Phase 2 から、本番の基準となる `main` ブランチに直接コミットするのではなく、作業用ブランチ（`feat/phase2-ci-cd`）を切って作業するフローを採用した。

```mermaid
flowchart LR
    Main1["main (常に安全・動作保証済み)"] -- "git checkout -b feat/phase2-ci-cd" --> Feat["作業ブランチで開発・コミット"]
    Feat -- "git push & Pull Request作成" --> PR["GitHub上で CI 自動検査<br/>(RuboCop / Brakeman / RSpec / Trivy)"]
    PR -- "全検査グリーン確認後に Merge!" --> Main2["新しい main<br/>(自動で GHCR へ本番イメージ Push!)"]
```

### なぜこの運用が重要なの？
1. **壊れたコードが `main` に入らない**：人間がうっかりミスをしても、Pull Request の段階で GitHub Actions（CI）が自動テストとセキュリティ検査を走らせ、赤信号を出してマージ前に食い止めてくれる。
2. **Phase 3（GitOps / Argo CD）の土台になる**：GitOps では「`main` ブランチに書かれている状態＝本番 Kubernetes クラスタのあるべき姿（Single Source of Truth）」として自動同期されるため、Pull Request がそのまま「本番変更の安全な承認ゲート」になる。
