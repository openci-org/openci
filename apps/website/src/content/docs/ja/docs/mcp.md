---
title: Claude Code・Codex と MCP
description: PR の URL をチャットに貼って、失敗したステップと前後のログを調べます。チームのシークレットも、値を手元のブラウザーで入力して登録できます。
---

## OpenCI にログインする

Claude Code と Codex は、OpenCI CLI に含まれる MCP（Model Context Protocol）サーバーを `openci mcp` で起動します。クライアントを使うマシンに Dart 3.11.5 以降を用意し、ターミナルで OpenCI にメールアドレスとパスワードでログインしてください。

```sh
dart install openci_cli_plus
openci login
openci status
```

`openci status` に、調べたいリポジトリと連携しているチームが表示されれば準備完了です。MCP はこのチームを使います。複数のチームに所属している場合の初回ログインや、`openci switch team` での切り替えは [CLI リファレンス](/ja/docs/cli/)を参照してください。

## プラグインをインストールする

利用するクライアントのコマンドをターミナルで実行します。OpenCI プラグインには MCP サーバーの設定と次のスキルが含まれます。

- `investigate-ci` は、ジョブの状態とログを使ってビルドの失敗を調べます。
- `configure-android-patrol` は、Android エミュレーターで Flutter の Patrol テストを実行するワークフローの作成やレビューに使えます。
- `configure-flutter-goldens` は、Flutter の VRT（ビジュアルリグレッションテスト）で、基準画像を Linux で撮影し、PR ごとに Linux のワークフローで比較する方法を説明します。

### Claude Code

```sh
claude plugin marketplace add openci-org/openci
claude plugin install openci@openci-plugins
```

### Codex

```sh
codex plugin marketplace add openci-org/openci
codex plugin add openci@openci-plugins
```

## PR の失敗を調べる

Claude Code または Codex CLI で新しいセッションを開き、`/mcp` で OpenCI の接続を確認します。OpenCI が実行された PR の URL を使って、次のように質問できます。

> `https://github.com/OWNER/REPO/pull/123` の CI はどのステップで失敗した？ エラーの前後のログと、そのジョブのダッシュボードリンクを見せて。

1. `find_jobs` は PR の URL（`pr_url`）に紐づくジョブを、過去のコミットも含めて探します。特定のコミットだけを調べるには、完全なコミット SHA（`commit_sha`）も渡します。PR がない場合は、`repository` と完全な SHA で検索できます。リポジトリは GitHub.com なら `owner/repo`、GitHub Enterprise なら HTTPS のリポジトリ URL を指定します。
2. `get_job_logs` は選んだジョブの `job_id` を受け取り、現在の試行のログを抜粋します。失敗したステップが記録されていれば `failed_step` に表示されます。OpenCI Cloud では `dashboard_url` からジョブを開けます。

再実行で成功に変わったときも、「再実行前に失敗した iOS のログを見せて」と続けて聞けます。`recent_runs` に対象の試行があれば、その試行の OpenCI の `run_id` を `job_id` と一緒に指定します。さらにログを読むときは、同じ `job_id` と `run_id` を使い、冒頭から読むには `first_cursor`、続きから読むには `next_cursor` を `cursor` に渡します。

## ジョブをキャンセルする

OpenCI CLI 0.12.0 以降では、現在のチームで待機中（`QUEUED`）または実行中（`IN_PROGRESS`）のジョブをキャンセルできます。`find_jobs` の結果から対象を選び、`job_id` と、`expected_retry_count` にそのジョブの `retry_count` を渡して `cancel_job` を呼び出します。成功すると `CANCELLED` が返り、実行中のワーカーは後処理に入ります。同じ引数で再送しても、対象は同じ試行です。

## チームのシークレットを登録する

OpenCI CLI 0.11.0 以降では、チャットでシークレットの名前だけを指定して登録を始められます。

> 今の OpenCI チームに `API_TOKEN` を登録したい。入力フォームを開いて。

`register_secret` が手元のブラウザーに一度限りのフォームを開きます。登録先のチームと名前を確認し、マスクされた欄に値を 1 行で入力して保存します。同じ名前があればその値を更新します。チャットには保存結果と登録先が返ります。新しい名前をワークフローで参照するには、対象のリポジトリで `openci sync --secrets` を実行してください。[シークレットの管理](/ja/docs/secrets/)

## MCP サーバーを直接登録する

MCP ツールだけを使いたい場合は、利用するクライアントに標準入出力（stdio）経由で `openci mcp` を登録します。プラグインを導入した場合は、同じサーバーがすでに設定されています。

**Claude Code**

```sh
claude mcp add --scope user --transport stdio openci -- openci mcp
```

**Codex**

```sh
codex mcp add openci -- openci mcp
```

どちらも新しいセッションの `/mcp` で接続を確認できます。[Claude Code の MCP 設定](https://code.claude.com/docs/en/mcp) · [Codex の MCP 設定](https://developers.openai.com/codex/mcp/)

## うまくいかないとき

- **サーバーが起動しない**場合は、クライアントを起動するターミナルで `openci --version` を実行します。コマンドが見つからない場合は、`openci` 実行ファイルのあるディレクトリを `PATH` に追加して、クライアントを開き直してください。ジョブとログの読み取りには CLI 0.9.0 以降、シークレットの登録には 0.11.0 以降が必要です。`openci update` で更新できます。
- **ジョブが見つからない**場合は、`openci status` でチームを確認します。検索結果が空でも `next_cursor` が返った場合は、同じ検索条件で次のページを取得できます。
- **ログが空または期限切れ**の場合は、ジョブの状態と、記録されていれば `failure_summary` を確認します。
