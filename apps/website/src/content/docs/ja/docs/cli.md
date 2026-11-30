---
title: CLIリファレンス
description: ターミナルからOpenCIへ。インストール、ログイン、チームの切り替えに必要なコマンド。
---

## インストール

Dart 3.11.5以降で、CLIをインストールします。

```sh
dart install openci_cli_plus
openci --help
```

コマンドが見つからない場合は、[DartのPATH設定](https://dart.dev/tools/dart-install)を確認してください。

## ログイン

`openci login` は、OpenCI にメールアドレスとパスワードで登録済みのアカウントに対応しています。プロンプトに OpenCI のメールアドレスとパスワードを入力します。Google ログインのみを使っている方は、[Web ダッシュボード](https://dashboard.openci.org/)でチームのシークレットを管理できます。`openci sync --paths` はログインせずにローカルで実行できます。

```sh
openci login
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

対話形式でチームを選びます。矢印キーで移動し、Enterで決定します。Escでキャンセルできます。

```sh
openci switch team
```

シークレット関連のコマンドは、切り替え後のチームに対して実行されます。

## Codex・Claude Code で CI の失敗を調べる

OpenCI プラグインには共通の調査用 Skill `investigate-ci` が含まれ、`openci mcp` でローカル MCP サーバーが起動します。クライアントの `PATH` から OpenCI CLI 0.9.0 以降を実行できる状態で `openci login` してください。`openci status` で調査対象のチームを確認し、必要に応じて `openci switch team` で切り替えます。

### Codex にインストールする

```sh
codex plugin marketplace add openci-org/openci
codex plugin add openci@openci-plugins
```

### Claude Code にインストールする

```sh
claude plugin marketplace add openci-org/openci
claude plugin install openci@openci-plugins
```

### 失敗したビルドについて質問する

新しいチャットに GitHub の PR URL を貼り、「どのステップで失敗した？ 原因がわかるログの行も見せて」と依頼します。Skill は `find_jobs` でジョブを探し、`get_job_logs` で失敗したステップのログを読みます。特定のコミットを調べるときは、完全な SHA を添えてください。

### MCP サーバーを直接登録する

MCP ツールだけを使う場合は、利用するクライアントのコマンドを実行します。プラグインをインストール済みなら、サーバーは登録済みです。

**Codex**

```sh
codex mcp add openci -- openci mcp
```

**Claude Code**

```sh
claude mcp add --scope user openci -- openci mcp
```

## コマンド一覧

| コマンド                     | 用途                                         |
| ---------------------------- | -------------------------------------------- |
| `openci login`               | リモート環境にログイン                       |
| `openci status`              | 現在のプロファイルとチームを確認             |
| `openci mcp`                 | ジョブとログを読む MCP サーバーを起動        |
| `openci switch team`         | 操作対象のチームを切り替え                   |
| `openci list secrets`        | シークレット名を一覧表示                     |
| `openci register secret`     | シークレットを登録・更新                     |
| `openci register secretFile` | ファイルをBase64で登録                       |
| `openci sync`                | シークレット定義とワークスペースパスを生成   |
| `openci sync --secrets`      | シークレット定義のみを生成                   |
| `openci sync --paths`        | ワークスペースパスのみを生成（ログイン不要） |
| `openci update`              | CLIを更新                                    |

`openci sync` はワークフローの作業コピーで実行します。`sync` の生成ファイルは `openci/generated/` に保存されます。ワークフローでは `generated/secrets.g.dart` と `generated/paths.g.dart` を import してください。

## 表示言語と更新

CLIのメッセージを日本語または英語に切り替えられます。

```sh
openci use japanese
openci use english
```

最新の安定版に更新するには、次のコマンドを使います。

```sh
openci update
```
