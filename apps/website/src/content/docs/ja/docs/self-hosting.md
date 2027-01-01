---
title: セルフホスト
description: Supabase を Docker Compose で起動し、Linux と macOS のビルド環境を接続します。
---

## 必要なもの

OpenCI の管理用に Linux ホスト、Docker Compose、メール認証コードを送る SMTP サーバー、GitHub App を用意します。ビルドだけを手元で試す場合は、[クイックスタート](/ja/docs/quickstart/)を参照してください。

| コンポーネント                    | 役割                                             |
| --------------------------------- | ------------------------------------------------ |
| Supabase Auth・Postgres・Realtime | ログイン、チーム管理、ビルド履歴とログの配信     |
| Supabase Vault・Storage           | シークレットの保管、成果物とキャッシュの保存     |
| GitHub App・Edge Functions        | Webhook の受信、ジョブの実行、Checks の更新      |
| Dart Planner                      | リポジトリのワークフローを解析し、実行対象を決定 |
| Incus・ZFS                        | Linux ジョブ用の VM を作成                       |
| Orchard・Apple Silicon 搭載 Mac   | macOS ジョブ用の VM を作成                       |

## セットアップ

1. [専用ホストの導入手順](https://github.com/openci-org/openci/blob/develop/supabase/runtime/OPERATIONS.md)に沿って Supabase と Dashboard を設定します。データベースと管理用のネットワークはビルド用 VM から分離します。
2. [Linux の設定](https://github.com/openci-org/openci/blob/develop/supabase/functions/INCUS.md)を行います。macOS ジョブも実行する場合は [Orchard](https://github.com/openci-org/openci/blob/develop/supabase/functions/ORCHARD.md) を接続します。
3. [GitHub App](https://github.com/openci-org/openci/blob/develop/supabase/functions/GITHUB.md) を設定し、Dashboard からリポジトリを連携します。テスト用の PR を作成し、GitHub Checks から実行中のログを確認します。

[CLI と MCP](/ja/docs/cli/) から接続するには、管理者が用意した Supabase の HTTPS URL と公開キーを使います。
