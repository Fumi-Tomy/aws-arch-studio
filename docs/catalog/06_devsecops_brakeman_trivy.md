# カテゴリ 06 深掘り解説：DevSecOps セキュリティ検査（Brakeman と Trivy）

この資料は、`LEARNING_NOTEBOOK.md` の技術カタログ「**コード脆弱性検査（Brakeman）**」と「**コンテナ検査（Trivy）**」の2つを単体で深く理解するための専門解説ノートである。実際のスキャン出力・`debug-1.9.2` 削除・リスク受容設定の操作ログは [Phase 2 実践・実験再現ログ](../experiments/phase2_ci_cd_and_devsecops_experiments.md) と紐づいている。

---

## 1. DevSecOps と「多層防御（Shift-Left Security）」の考え方

従来の開発では、アプリが全部完成してリリースする直前にセキュリティ部門がまとめて診断していたため、問題が見つかると手戻りが巨大になっていた。
**DevSecOps（シフトレフト・セキュリティ）** では、開発の最も早い段階（コードを Push / PR した瞬間）に自動セキュリティ検査を組み込む。

その際、**「自分たちが書いたコードのミス」と「借りてきた OS やライブラリの脆弱性」はまったく別物** なので、専門の異なる2つのスキャナ（**Brakeman** と **Trivy**）を組み合わせて網羅する。

```mermaid
flowchart TB
    subgraph AppLayer["1. 自分たちが書いた Rails コード層"]
        B["Brakeman (SAST)<br/>SQLi / XSS / Mass Assignment / CSRF 等を静的解析"]
    end

    subgraph ContainerLayer["2. 土台のコンテナイメージ丸ごと層 (OS + Gem + ファイル)"]
        T["Trivy (Container & SCA & Secret Scanner)<br/>Debian パッケージCVE / 全GemのCVE / 秘密鍵混入をX線検査"]
    end

    AppLayer --> Gate["両方クリアした安全なイメージだけが GHCR へ進む！"]
    ContainerLayer --> Gate
```

---

## 2. Brakeman（Rails 専用 SAST）の完全解説

### 2.1 何のために使うの？（Why）
**SAST（Static Application Security Testing：静的アプリケーションセキュリティテスト）** と呼ばれるジャンルのツールで、Ruby on Rails 専用に作られている。人間がうっかり「外部から来たパラメータをそのまま SQL や HTML に繋いでしまった！」という危険な設計ミスを、0.3秒ほどの超高速解析で見つけ出してくれる。

### 2.2 どこで設定しているの？（Where）
* `studio-web/Gemfile` ＆ `cfn-generator/Gemfile`（`gem "brakeman", require: false`）
* **`studio-web/config/brakeman.yml`** ＆ **`cfn-generator/config/brakeman.yml`**（Brakeman が自動参照する設定ファイル）
* `.github/workflows/ci.yml` の `bundle exec brakeman -q --no-pager` ステップ（警告が1件でも見つかると終了コード `0` 以外を返して CI をストップさせる）

### 2.3 どのファイルを参照して、何をチェックしているの？（What & How）
Brakeman は単一のファイルを見るのではなく、**Rails アプリ全体のデータの流れ（Taint Analysis：汚染データ追跡）** を行う。
`config/routes.rb` → `app/controllers/` → `app/models/` → `app/views/` → `config/` → `Gemfile.lock` を一気通貫で読み込み、約80種類の検査を実施する。代表的なチェック項目は以下の通り：

| 検査カテゴリ | どんな危険を見張っている？ | 私たちのコードで安全と判定された理由 |
| :--- | :--- | :--- |
| **SQL Injection (`SQL`)** | `User.where("name = '#{params[:name]}'")` のように入力文字を直接 SQL に埋め込んで DB を乗っ取られる穴 | ActiveRecord の安全なメソッド（`find`, `find_by`, `create!`）のみを使っているため合格 |
| **Cross-Site Scripting (`CrossSiteScripting`)** | 悪意ある `<script>` タグが画面でそのまま実行される穴 | ERB の標準 `<%= ... %>`（自動エスケープ）を使い、危険な `raw` 等を使っていないため合格 |
| **Mass Assignment (`PermitAttributes`)** | 許可していない管理者権限フラグなどを勝手に書き換えられる穴 | `TemplatesController` で Strong Parameters（`permit(...)`）を正しく使っているため合格 |
| **Command Injection (`Execute`)** | 外部入力を OS コマンド（`` `ls #{params[:dir]}` `` 等）に渡してサーバーを乗っ取られる穴 | OS コマンド呼び出し自体を行っていないため合格 |
| **サポート期限検査 (`EOLRails` / `EOLRuby`)** | セキュリティパッチ提供が終了した古い Ruby / Rails を使っていないか | ここが初回スキャンで反応！（次項参照） |

### 2.4 実務で超重要な「リスク受容（例外管理）」のやり方
初回スキャンで `EOLRails`（Rails 7.1.6 のサポート終了警告）が1件検出された。
このプロジェクトでは「手元の Rails 7.1 参考書と画面・コードを一致させて学ぶ」という明確な設計方針があるため、Rails 8 へ上げないという意思決定をしている。

ここでやってはいけないアンチパターンと、私たちが採った正しい対策を比べよう：
* **ダメな対策**：CI で `brakeman --no-exit-on-warn`（警告が出ても CI を落とさない）にする → これだと明日うっかり本物の SQL インジェクションを書いても CI が通ってしまう！
* **正しい対策（`config/brakeman.yml`）**：
  ```yaml
  :skip_checks:
    - CheckEOLRails
  ```
  「なぜこの1項目だけを除外するのか」をコメントで残し、該当チェックだけをピンポイントでリスク受容する。残りの約79種類の脆弱性検査はすべて厳格にオンのまま CI を守ってくれる。

---

## 3. Trivy（コンテナ＆依存関係＆秘密情報スキャナ）の完全解説

### 3.1 何のために使うの？（Why）
コンテナイメージの中には、私たちが書いた数十ファイル以外に、**Debian Linux のシステムパッケージが約100個**、**Ruby の Gem ライブラリが約60〜100個** 入っている。世界中のセキュリティ研究者が毎日新しい脆弱性（**CVE**: Common Vulnerabilities and Exposures という世界共通の脆弱性番号が付く）を発見しているため、出荷前のコンテナイメージを丸ごとスキャンして危険な部品が紛れていないか検査する必要がある。

### 3.2 どこで設定しているの？（Where）
1. **`.github/workflows/ci.yml`** の `aquasecurity/trivy-action@v0.36.0` ステップ：
   ```yaml
   with:
     image-ref: ${{ fromJSON(steps.meta.outputs.json).tags[0] }}
     format: "table"
     exit-code: "1"
     ignore-unfixed: true
     vuln-type: "os,library"
     scanners: "vuln,secret"
     severity: "CRITICAL,HIGH"
     trivyignores: ".trivyignore"
   ```
2. **リポジトリ直下の `.trivyignore`**：リスク受容した CVE 番号と、その理由・緩和策を記録する台帳ファイル。

### 3.3 各設定パラメータの意味（これを知っておけば実務でもそのまま使える！）
* `vuln-type: "os,library"`：Linux OS パッケージ（`os`）と、Ruby Gem などのプログラミング言語ライブラリ（`library`）の両方を検査する。
* `scanners: "vuln,secret"`：脆弱性（`vuln`）だけでなく、AWS キーや秘密鍵などの機密情報ファイル混入（`secret`）も同時に検査する。
* `severity: "CRITICAL,HIGH"`：5段階（CRITICAL / HIGH / MEDIUM / LOW / UNKNOWN）のうち、悪用リスクの高い重大（CRITICAL）と高（HIGH）をゲート対象にする。
* `ignore-unfixed: true`：OS 開発元（Debian 等）がまだ修正パッチを世に出していない軽微・未修正案件は除外し、「**アップデートや削除という対策手段が存在するのに放置している脆弱性**」を確実に炙り出す実務の定番設定。
* `exit-code: "1"`：未受容の HIGH / CRITICAL が1件でも見つかったら、即座にジョブを異常終了（赤信号）させ、後続の GHCR Push を強制ブロックする！

### 3.4 Trivy はコンテナの中の「どのファイル」を見ているの？
Trivy はビルドされたコンテナイメージの内部ファイルシステムを直接解析する：
1. **`/var/lib/dpkg/status`（Debian のパッケージ台帳）**：`curl`, `libc6`, `openssl`, `libpq5` などの正確なバージョンを読み取る → `Dockerfile` で `apt-get upgrade -y` と最小パッケージ化を行った結果、**OS 脆弱性は 0件** だった！
2. **コンテナ内の全 `*.gemspec` ファイル**：
   * `/usr/local/bundle/ruby/3.3.0/specifications/*.gemspec`（私たちが `Gemfile` で入れた本番 Gem 群）
   * `/usr/local/lib/ruby/gems/3.3.0/specifications/*.gemspec`（**Ruby 公式ベースイメージに最初から入っていた標準同梱 Gem 群！**）

### 3.5 Phase 2 で体験した「発見 → 根治 → リスク受容」のリアルな流れ
Phase 2 でローカル Trivy スキャンを走らせたとき、実際に2種類の検出が出た。それぞれへの対処法こそが DevSecOps の真髄だ：

1. **対処①：直せるものは根本修正（Remediation）！**
   * **検出**：Ruby ベースイメージ標準同梱の `/usr/local/lib/ruby/gems/3.3.0` 内にあった `debug-1.9.2`（リモートデバッガ `rdbg`）に CRITICAL 脆弱性2件（`CVE-2026-162279`, `CVE-2026-162280`）。
   * **対策**：本番コンテナにデバッガ自体が不要かつ危険なため、両方の本番 `Dockerfile` に `gem uninstall -i /usr/local/lib/ruby/gems/3.3.0 -aIx debug` を追記して物理削除し、完全にゼロにした。
2. **対処②：直せない既知要因は緩和策を確認してリスク受容（Risk Acceptance）！**
   * **検出**：参考書に合わせて固定している Rails 7.1.6 の `activestorage` 等に対する既知 CVE（修正版が Rails 7.2 / 8.0 以降にしか存在しないもの）。
   * **緩和策の確認**：検出の大半を占める Active Storage のファイルアップロード機能や画像変換ライブラリ（ImageMagick / `libvips`）は本アプリで一切使用しておらず、コンテナからも削除済みであるため悪用経路がないことを確認。
   * **対策**：`.trivyignore` に該当 CVE ID とその理由・緩和策を明記して管理下に置いた。これにより、今後 `puma` や `nokogiri`、`pg`、OS パッケージに新しい脆弱性が出たときは即座に CI が検知して止めてくれる状態を維持している。
