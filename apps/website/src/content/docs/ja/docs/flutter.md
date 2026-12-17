---
title: Flutterのビルドとテスト
description: Flutter SDK のバージョンを指定し、単体テストと統合テストを実行して Android・iOS アプリをビルドします。
---

## Flutter のバージョンを指定する

`openci_workflow` 0.12.0 以降では、アプリで使うバージョンに対応する `FlutterVersion` の列挙値を `OpenCI.init` に直接指定します。CI は依存関係を解決する前にそのバージョンを選択します。省略時はビルドイメージの既定の SDK が使われます。ローカル実行では、手元でパスの通っている Flutter SDK を使います。

```dart
final ci = await OpenCI.init(
  workflowName: 'Flutter CI',
  ciTriggers: [CITrigger.pullRequest(branch: 'main')],
  flutterVersion: FlutterVersion.v3_47_8,
);
```

## 依存関係を取得する

解析やテストの前に、プロジェクトの依存関係を取得します。

```dart
await ci.run('flutter pub get');
```

## 静的解析とテスト

Flutterのコマンドは、専用のヘルパーから呼び出せます。

```dart
await ci.flutter.staticAnalysis();
await ci.flutter.unitTests();
```

独自のフラグを指定したいときは `ci.run` でコマンドを直接実行できます。

```dart
await ci.run('flutter analyze --fatal-infos');
```

## iOS シミュレータで Flutter の統合テストを実行する

ワークフローを実行する Mac に Xcode と対応する iOS シミュレータランタイムをインストールしてください。既定の端末は iPhone 17 Pro で、iOS 26 以降が必要です。

シミュレータの端末 ID を `flutter test` に渡します。テストファイルのパスはアプリの `integration_test` 内のファイルに合わせて変更してください。

```dart
final simulator = await ci.launchIosSimulator();
try {
  await ci.run(
    'flutter test integration_test/app_startup_test.dart -d ${simulator.id}',
  );
} finally {
  await simulator.dispose();
}
```

`launchIosSimulator()` は新しく作成した端末の起動完了まで待ちます。テストに失敗した場合も `finally` でシミュレータを終了・削除し、ワークフローはテストの失敗を報告します。

## Androidをビルドする

APKとAndroid App Bundleのビルドに対応しています。

```dart
await ci.flutter.buildApk();
await ci.flutter.buildAab();
```

`flavor` を指定すると、Flutterの `--flavor` オプションに渡されます。省略時はFlutterの既定の選択を使います。

```dart
await ci.flutter.buildApk(flavor: 'staging');
await ci.flutter.buildAab(flavor: 'production');
```

> Flavorはアプリ側に設定が必要です。署名やストアへの配布も、ビルドとは別に設定します。

## iOSをビルドする

任意のFlutterコマンドを `ci.run` で実行できます。署名をせずにビルドを確認する例です。

```dart
await ci.run('flutter build ios --no-codesign');
```

macOS上のXcodeと、プロジェクトが必要とする依存関係を用意してください。TestFlightやApp Storeへの配布では、別途署名・配布の設定が必要です。

## パッケージごとに実行する

モノレポでは、呼び出しごとの `dir` で対象ディレクトリを選びます。

```dart
await ci.flutter.staticAnalysis(dir: 'apps/mobile');
await ci.flutter.unitTests(dir: 'apps/mobile');
await ci.flutter.buildApk(dir: 'apps/mobile');
```
