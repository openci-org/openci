---
title: CLIリファレンス
description: OpenCI CLI のインストールとログイン、チームの切り替え、シークレットとワークフロー定義の操作に使うコマンドをまとめます。
---

## インストール

Dart 3.11.5以降で、CLIをインストールします。

```sh
dart install openci_cli_plus
openci --help
```

コマンドが見つからない場合は、[DartのPATH設定](https://dart.dev/tools/dart-install)を確認してください。

## ログイン

`openci login` を実行し、OpenCI に登録済みのメールアドレスとパスワードを入力します。Google ログインのみを使っている方は、チームのシークレットを [Web ダッシュボード](https://dashboard.openci.org/)で管理できます。

```sh
openci login
```

複数のチームに所属している場合、CLI にチーム名と ID が表示されます。`TEAM_ID` を使いたいチームの ID に置き換えて、ログインを完了します。

```sh
openci login --team-id TEAM_ID
```

別のサーバーを使う場合は、HTTPSのURLを指定します。

```sh
openci login --server https://ci.example.com
```

セルフホストのFirebaseプロジェクトを使う場合は、`--firebase-api-key` でそのプロジェクトのWeb APIキーも指定します。

## 現在の状態を確認する

現在のプロファイル、サーバー、チームを確認します。

```sh
openci status
```

## チームを切り替える

所属チームの一覧では、現在のチームに `*` が付きます。切り替えるにはターミナルで `openci switch team` を実行し、矢印キーで選んで Enter で確定します。Esc でキャンセルできます。

```sh
openci list teams
openci switch team
```

シークレットの操作と MCP からのジョブ検索には、ここで選んだチームが使われます。

## Codex・Claude Code で CI の失敗を調べる

PR の URL をチャットに貼ると、失敗したステップと前後のログを調べられます。[Claude Code・Codex と MCP](/ja/docs/mcp/)

- <a id="claude-code-にインストールする" href="/ja/docs/mcp/#claude-code">Claude Code にプラグインを入れる</a>
- <a id="codex-にインストールする" href="/ja/docs/mcp/#codex">Codex にプラグインを入れる</a>
- <a id="失敗したビルドについて質問する" href="/ja/docs/mcp/#pr-の失敗を調べる">失敗した PR や再実行前のログについて質問する</a>
- <a id="mcp-サーバーを直接登録する" href="/ja/docs/mcp/#mcp-サーバーを直接登録する">MCP サーバーを直接登録する</a>

## コマンド一覧

| コマンド                           | 用途                                                                                           |
| ---------------------------------- | ---------------------------------------------------------------------------------------------- |
| `openci login`                     | リモート環境にログイン                                                                         |
| `openci status`                    | 現在のプロファイルとチームを確認                                                               |
| `openci list teams`                | 所属チームの名前と ID を表示                                                                   |
| `openci switch team`               | 操作対象のチームを切り替え                                                                     |
| `openci mcp`                       | ジョブの検索、ログの取得、シークレットの登録に使う MCP サーバーを起動                          |
| `openci list secrets`              | シークレット名を一覧表示                                                                       |
| `openci register secret`           | シークレットを登録・更新                                                                       |
| `openci register secretFile`       | ファイルをBase64で登録                                                                         |
| `openci delete secret SECRET_NAME` | 指定した名前のシークレットをチームから削除                                                     |
| `openci sync`                      | シークレット定義とワークスペースパスを生成                                                     |
| `openci sync --secrets`            | シークレット定義のみを生成                                                                     |
| `openci sync --paths`              | ワークスペースパスのみを生成（ログイン不要）                                                   |
| `openci --update-goldens`          | Linux で Flutter の golden 画像を生成し、手元のパッケージに書き戻す。対象は `--dir` で指定可能 |
| `openci setup asc-keys`            | Apple Silicon Mac で App Store Connect API キーと iOS 証明書用の秘密鍵を準備                   |
| `openci setup ios-certificate-key` | iOS 証明書用の秘密鍵を準備                                                                     |
| `openci update`                    | CLIを更新                                                                                      |

`openci sync` はワークフローの作業コピーで実行します。`sync` の生成ファイルは `openci/generated/` に保存されます。ワークフローでは `generated/secrets.g.dart` と `generated/paths.g.dart` を import してください。値の登録からワークフローで参照するまでの手順は[シークレットの管理](/ja/docs/secrets/)を参照してください。

## 表示言語と更新

CLIのメッセージを日本語または英語に切り替えられます。

```sh
openci use japanese
openci use english
```

インストール済みのバージョンを確認し、pub.dev の最新安定版に更新できます。

```sh
openci --version
openci update
```
