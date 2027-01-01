///
/// Generated file. Do not edit.
///
// coverage:ignore-file
// ignore_for_file: type=lint, unused_import

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:slang/generated.dart';
import 'strings.g.dart';

// Path: <root>
class TranslationsJa extends Translations
    with BaseTranslations<AppLocale, Translations> {
  /// You can call this constructor and build your own translation instance of this locale.
  /// Constructing via the enum [AppLocale.build] is preferred.
  TranslationsJa({
    Map<String, Node>? overrides,
    PluralResolver? cardinalResolver,
    PluralResolver? ordinalResolver,
    TranslationMetadata<AppLocale, Translations>? meta,
  }) : assert(
         overrides == null,
         'Set "translation_overrides: true" in order to enable this feature.',
       ),
       $meta =
           meta ??
           TranslationMetadata(
             locale: AppLocale.ja,
             overrides: overrides ?? {},
             cardinalResolver: cardinalResolver,
             ordinalResolver: ordinalResolver,
           ),
       super(
         cardinalResolver: cardinalResolver,
         ordinalResolver: ordinalResolver,
       ) {
    super.$meta.setFlatMapFunction(
      $meta.getTranslation,
    ); // copy base translations to super.$meta
    $meta.setFlatMapFunction(_flatMapFunction);
  }

  /// Metadata for the translations of <ja>.
  @override
  final TranslationMetadata<AppLocale, Translations> $meta;

  /// Access flat map
  @override
  dynamic operator [](String key) =>
      $meta.getTranslation(key) ?? super.$meta.getTranslation(key);

  late final TranslationsJa _root = this; // ignore: unused_field

  @override
  TranslationsJa $copyWith({
    TranslationMetadata<AppLocale, Translations>? meta,
  }) => TranslationsJa(meta: meta ?? this.$meta);

  // Translations
  @override
  late final _Translations$common$ja common = _Translations$common$ja._(_root);
  @override
  late final _Translations$auth$ja auth = _Translations$auth$ja._(_root);
  @override
  late final _Translations$secrets$ja secrets = _Translations$secrets$ja._(
    _root,
  );
  @override
  late final _Translations$settings$ja settings = _Translations$settings$ja._(
    _root,
  );
  @override
  late final _Translations$githubApp$ja githubApp =
      _Translations$githubApp$ja._(_root);
  @override
  late final _Translations$team$ja team = _Translations$team$ja._(_root);
  @override
  late final _Translations$logs$ja logs = _Translations$logs$ja._(_root);
  @override
  late final _Translations$billing$ja billing = _Translations$billing$ja._(
    _root,
  );
  @override
  late final _Translations$language$ja language = _Translations$language$ja._(
    _root,
  );
  @override
  late final _Translations$flowEditor$ja flowEditor =
      _Translations$flowEditor$ja._(_root);
}

// Path: common
class _Translations$common$ja extends Translations$common$en {
  _Translations$common$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get save => '保存';
  @override
  String get cancel => 'キャンセル';
  @override
  String get delete => '削除';
  @override
  String get close => '閉じる';
  @override
  String error({required Object error}) => 'エラー: ${error}';
  @override
  String get invite => '招待';
  @override
  String get retry => '再試行';
  @override
  String get loading => '読み込み中...';
  @override
  String get errorOccurred => 'エラーが発生しました';
  @override
  String get reload => '再読み込み';
  @override
  String get networkFailed => '接続できませんでした。ネットワークを確認して、もう一度お試しください。';
  @override
  String get operationFailed => '操作を完了できませんでした。もう一度お試しください。';
}

// Path: auth
class _Translations$auth$ja extends Translations$auth$en {
  _Translations$auth$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get signInSubtitle => 'アカウントにサインイン';
  @override
  String get otpTeamHint => '6桁の認証コードをメールで送ります。\n認証が完了するとチームを作成します。';
  @override
  String get email => 'メールアドレス';
  @override
  String get login => 'サインイン';
  @override
  String get termsOfService => '利用規約';
  @override
  String get operationFailed => '認証を完了できませんでした。もう一度お試しください。';
  @override
  String get createAccount => 'アカウントを作成';
  @override
  String get register => 'アカウント登録';
  @override
  String get welcomeBack => 'おかえりなさい';
  @override
  String get signInHint => '登録したメールアドレスに\n6桁の認証コードを送ります。';
  @override
  String get switchToLogin => '登録済みの方はサインイン';
  @override
  String get switchToRegister => '初めての方はアカウント登録';
  @override
  String termsAgreement({required Object terms}) => '${terms}に同意する';
  @override
  String get enterCode => '認証コードを入力';
  @override
  String get codeSent => '6桁のコードを次のアドレスに送りました。';
  @override
  String get changeEmail => '変更';
  @override
  String get verifyRegistration => '認証して登録';
  @override
  String get codeExpiry => 'コードの有効期限は送信から10分です。';
  @override
  String get invalidCode => 'コードが違うか、有効期限が切れています。';
  @override
  String get codeResent => '新しいコードを送りました。10分間有効です。';
  @override
  String get resendCode => 'コードを再送';
  @override
  String get checkInbox => '受信トレイをご確認ください';
}

// Path: secrets
class _Translations$secrets$ja extends Translations$secrets$en {
  _Translations$secrets$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get management => 'シークレット管理';
  @override
  String get managementHint => 'KeyとValueの追加・編集・削除';
  @override
  String get emptyTitle => 'まだシークレットがありません';
  @override
  String get emptyHint => 'APIキーやトークンを保存すると、チームのフローからKeyで参照できます。';
  @override
  String get today => '今日 更新';
  @override
  String get yesterday => '昨日 更新';
  @override
  String daysAgo({required Object days}) => '${days}日前に更新';
  @override
  String get addTitle => 'シークレットを追加';
  @override
  String get editTitle => 'シークレットを編集';
  @override
  String get add => '追加する';
  @override
  String get save => '変更を保存';
  @override
  String get enterKey => 'Keyを入力';
  @override
  String get keyHint => 'チーム内で重複しない名前（例：DEPLOY_TOKEN）';
  @override
  String get editKeyHint => 'フローから参照する名前です。';
  @override
  String get renameHint => 'Keyを変更したら、フローの参照名も更新してください。';
  @override
  String get teamAccessHint =>
      'チームの全リポジトリで、プッシュやPRで実行するフローに値を渡します。フォークからのPRには渡しません。';
  @override
  String get pasteHint => '複数行のValueは右の貼り付けボタンを使ってください。';
  @override
  String get pasted => '複数行のValueを貼り付けました。変更するにはクリアしてください。';
  @override
  String get keySuggestions => 'Keyの候補';
  @override
  String get duplicateKey => 'このKeyはすでに使われています。';
  @override
  String get teamLimit => 'チームのシークレットの上限を超えます。Keyの数、値の合計サイズ、行数のいずれかを減らしてください。';
  @override
  String get invalidKey =>
      '先頭は英字か _ にしてください。英数字と _ - . が使えます（最大255文字）。予約名は使えません。';
  @override
  String get clear => 'すべて消去';
  @override
  String get done => '完了';
  @override
  String get valueHint => '保存後はValueを再表示できません。';
  @override
  String get newValue => '新しいValue（任意）';
  @override
  String get keepValue => '空欄のままなら、現在のValueを維持します。';
  @override
  String get replaceValue => '保存すると、現在のValueを上書きします。';
  @override
  String get invalidValue => 'Valueは1〜65,536バイトで入力してください。';
  @override
  String get deleteSecret => 'シークレットを削除';
  @override
  String get deleteTitle => '削除しますか？';
  @override
  String deleteWarning({required Object name}) =>
      '「${name}」を削除すると、このKeyを使うフローが失敗する可能性があります。削除は取り消せません。';
  @override
  String get noSecrets => 'シークレットが見つかりません';
  @override
  String get addSecret => 'シークレット追加';
  @override
  String get editSecret => 'シークレット編集';
  @override
  String get secretName => 'シークレット名';
  @override
  String get secretValue => 'シークレット値';
  @override
  String get newSecretValue => '新しいシークレット値（空欄で現在の値を維持）';
  @override
  String get enterSecretName => 'シークレット名を入力してください';
  @override
  String get enterSecretValue => 'シークレット値を入力してください';
  @override
  String get adding => 'シークレットを追加中...';
  @override
  String get addedSuccess => 'シークレットが追加されました';
  @override
  String get updatedSuccess => 'シークレットが更新されました';
  @override
  String get inputModeText => 'テキスト';
  @override
  String get inputModeFile => 'ファイル';
  @override
  String get uploadFile => 'ファイルをアップロード';
  @override
  String get orUploadFile => 'クリックしてファイルを選択';
  @override
  String get enterValueOrUpload => '値を入力するかファイルをアップロードしてください';
  @override
  String get lastUpdated => '最終更新';
  @override
  String get viewSecretValue => '値を表示';
  @override
  String get secretValueTitle => 'シークレット値';
  @override
  String get secretValueLoading => 'シークレット値を読み込み中';
  @override
  String get copySecretValue => '値をコピー';
  @override
  String get copiedSecretValue => 'シークレット値をコピーしました';
  @override
  String get title => 'シークレット';
  @override
  String get loading => 'シークレットを読み込み中';
  @override
  String get fileLoaded => 'ファイル読み込み済み';
  @override
  String get keepCurrentValue => '値を空欄にすると現在のシークレットを維持します';
  @override
  String get codeSigningTitle => 'iOSコード署名';
  @override
  String get certificateExplanation => 'iOSビルド用の証明書秘密鍵を生成します。自動コード署名に必要です。';
  @override
  String get certificateGenerated => '証明書秘密鍵を生成しました';
  @override
  String get generateCertificate => '証明書秘密鍵を生成';
  @override
  String get signInRequired => 'シークレットを管理するにはログインしてください。';
  @override
  String get contextChanged => 'アカウントまたはチームが変わりました。もう一度お試しください。';
  @override
  String get invalidInput => 'シークレットの名前と値を確認してください。';
  @override
  String get notFound => 'シークレットが見つかりません。再読み込みしてください。';
  @override
  String get deleteConfirm => 'このシークレットを削除しますか？';
  @override
  String get deletedSuccess => 'シークレットを削除しました';
}

// Path: settings
class _Translations$settings$ja extends Translations$settings$en {
  _Translations$settings$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get title => '設定';
  @override
  String get preferences => '環境設定';
  @override
  String get emailVerification => 'メールアドレスの確認';
  @override
  String get emailVerified => '確認済み';
  @override
  String get emailVerificationRequired =>
      '他のチームに参加するにはメールアドレスの確認が必要です。確認メール内のリンクを開いてください。';
  @override
  String get sendVerificationEmail => '認証コードを送信';
  @override
  String get refreshEmailVerification => '確認状態を更新';
  @override
  String get verificationEmailSent => '確認メールを送信しました。受信トレイを確認してください。';
  @override
  String get emailStillUnverified => 'まだ確認できていません。確認メール内のリンクを開いてください。';
  @override
  String get emailVerificationFailed => 'メール確認の操作に失敗しました。もう一度お試しください。';
  @override
  String get emailVerificationRateLimited => '操作が多すぎます。しばらく待ってからお試しください。';
  @override
  String get returnToCloud => 'OpenCI Cloudに戻す';
  @override
  String get appVersion => 'アプリバージョン';
  @override
  String get logout => 'サインアウト';
  @override
  String get logoutSuccess => 'ログアウトしました';
  @override
  String logoutFailed({required Object error}) => 'ログアウトに失敗: ${error}';
  @override
  String get deleteAccount => 'アカウント削除';
  @override
  String get deleteConfirmTitle => 'アカウント削除';
  @override
  String get deleteConfirmMessage =>
      '本当にアカウントを削除しますか？この操作は元に戻せません。すべてのデータが完全に削除されます。';
  @override
  String get deleteSuccess => 'アカウントが削除されました';
  @override
  String get noUserSignedIn => '現在サインインしているユーザーがいません';
  @override
  String get requiresRecentLogin => 'アカウンを削除する前に、一度ログアウトしてから再度ログインしてください';
  @override
  String deleteFailed({required Object error}) => 'アカウントの削除に失敗: ${error}';
  @override
  String get manageBilling => '課金を管理';
  @override
  String get billingDescription => 'チームの利用状況・請求履歴・支払い方法';
  @override
  String get teamSection => 'カンバン';
  @override
  String get account => 'アカウント';
  @override
  String get logoutDescription => '現在のアカウントからサインアウト';
  @override
  String get teamLoadFailed => 'チーム情報を読み込めませんでした';
  @override
  String get flows => 'フロー';
  @override
  String get repositories => 'フローとリポジトリ';
  @override
  String get connections => '接続';
  @override
  String get services => 'サービスとシークレット';
  @override
  String get appAccount => 'アプリとアカウント';
  @override
  String get confirmLogout => 'サインアウトしますか？';
  @override
  String get logoutHint => 'サインアウトしても、チームの接続と実行中のフローはそのまま維持されます。';
  @override
  String get flowHint => 'フローの作成・編集と実行結果';
  @override
  String get connectionHint => 'GitHubと連携すると、このチームのフローを確認できます。';
}

// Path: githubApp
class _Translations$githubApp$ja extends Translations$githubApp$en {
  _Translations$githubApp$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get title => 'GitHub連携';
  @override
  String get connect => 'GitHubと連携';
  @override
  String get intro => 'GitHubで認証し、ビルドやテストに使う\nリポジトリを1つ選びます。';
  @override
  String get team => '連携先のチーム';
  @override
  String get switchTeam => 'チームの管理・切り替え';
  @override
  String get signIn => 'GitHubで認証する';
  @override
  String get seeAccess => '必要なアクセス権を確認';
  @override
  String get free => '初月の無料枠';
  @override
  String get minutes => 'macOS 100分 ・ Linux 1,000分';
  @override
  String get freeDetails =>
      'ホステッド版では登録日から1か月間、OSごとに無料枠が適用されます。セルフホスト環境の利用条件は管理者にご確認ください。';
  @override
  String get setup => '初回セットアップ';
  @override
  String get flow => 'フローを作成';
  @override
  String get test => '接続と初回テスト';
  @override
  String get required => '必要なアクセス権';
  @override
  String get allow => 'GitHubで許可すること';
  @override
  String get allowBody => 'ビルドやテストに使うコードを、OpenCI が扱えるようにします。';
  @override
  String get read => 'コードの読み取り';
  @override
  String get readBody => 'アプリの構成やテストを検出し、ビルドを実行します。';
  @override
  String get write => 'コードの書き込み';
  @override
  String get writeBody => '承認した修正のブランチやプルリクエストを作成します。';
  @override
  String get scope => 'GitHub App の設定で、アクセスを許可するリポジトリを指定できます。';
  @override
  String get back => '戻る';
  @override
  String get waiting => 'GitHubで認証中';
  @override
  String get renewing => 'GitHubで再認証中';
  @override
  String get returnHint => 'GitHubで認証が完了すると、\n自動でアプリに戻ります。';
  @override
  String get cancelAuth => '認証をキャンセル';
  @override
  String get cancelled => '認証をキャンセルしました';
  @override
  String get noChange => '連携内容は変更されていません。';
  @override
  String get again => 'もう一度GitHubで認証する';
  @override
  String get goBack => '元の画面に戻る';
  @override
  String get choose => 'リポジトリを選択';
  @override
  String get chooseBody => 'このチームで使うリポジトリを1つ選びます。';
  @override
  String get verified => 'GitHubで認証済み';
  @override
  String branch({required Object branch}) => 'ブランチ ・ ${branch}';
  @override
  String get missing => 'リポジトリが見つからないとき';
  @override
  String get detect =>
      'このリポジトリに push できる人は、CI でチームの共有 Secrets を利用できます。ビルドには料金が発生する場合があります。';
  @override
  String get link => '連携して CI を許可';
  @override
  String get repoAccess => 'リポジトリのアクセス権';
  @override
  String get settings => 'GitHub App の設定';
  @override
  String get checkSettings => 'OpenCI に対象のリポジトリへのアクセスが許可されているか確認します。';
  @override
  String get yourAccess => '自分の権限';
  @override
  String get checkWrite => '認証したアカウントに書き込み権限が必要です。';
  @override
  String get otherTeam => 'ほかのチームとの連携';
  @override
  String get checkTeam => '別のチームに連携済みのリポジトリは選べません。';
  @override
  String get openSettings => 'GitHub App の設定を開く';
  @override
  String get changeAllowed => '許可するリポジトリを変更';
  @override
  String get reload => '一覧を更新';
  @override
  String get switchAccount => '別のアカウントで認証';
  @override
  String get connected => '連携済み';
  @override
  String get repository => 'GitHub リポジトリ';
  @override
  String get manage => '連携の管理';
  @override
  String get update => '連携を更新';
  @override
  String get updateHint => 'GitHubで再認証して権限を確認';
  @override
  String get change => 'アクセス権を変更';
  @override
  String get another => '別のリポジトリを連携';
  @override
  String get pick => 'チームに連携するリポジトリを選択';
  @override
  String get noAccess => 'リポジトリにアクセスできないとき';
  @override
  String get denied => 'リポジトリにアクセスできません';
  @override
  String get accessHelp => 'アクセスできないとき';
  @override
  String get accessBody => 'リポジトリの権限や連携先を確認してから、もう一度認証してください。';
  @override
  String get renew => 'GitHubで再認証する';
  @override
  String get changeTitle => 'アクセス権の変更';
  @override
  String get onGitHub => 'GitHubでアクセス権を変更';
  @override
  String get changeBody => 'GitHub App の設定で、OpenCI にアクセスを許可するリポジトリを選びます。';
  @override
  String get selectAndSave => '対象のリポジトリを選択し、「Save」で保存します。';
  @override
  String get returnApp => 'OpenCI に戻る';
  @override
  String get reauthorizeHint => '変更を反映するため、GitHubでもう一度認証します。';
  @override
  String get approval => '組織の設定によっては、管理者の承認が必要です。';
  @override
  String get apply => '再認証して変更を反映';
  @override
  String get confirm => '連携を更新しますか？';
  @override
  String get authorized => 'GitHubで再認証しました';
  @override
  String get checked => 'アクセス権を確認しました。';
  @override
  String get same => '連携先のチームとリポジトリは変わりません。';
  @override
  String get updated => '連携を更新しました';
  @override
  String get linked => 'リポジトリを連携しました';
  @override
  String get ready => 'ビルドとテストを設定できます。';
  @override
  String get run => 'ビルドとテストを実行できます。';
  @override
  String get open => '連携の管理を開く';
  @override
  String get returnManage => '連携の管理に戻る';
  @override
  String get done => '完了';
  @override
  String get entry => '連携の更新・アクセス権の変更';
  @override
  String get loadFailed => 'GitHubの連携情報を取得できませんでした。';
  @override
  String get failed => 'GitHubの認証に失敗しました';
}

// Path: team
class _Translations$team$ja extends Translations$team$en {
  _Translations$team$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get myTeams => '所属チーム';
  @override
  String get management => 'チーム管理';
  @override
  String get settings => 'チーム設定';
  @override
  String initialName({required Object name}) => '${name} のチーム';
  @override
  String get editName => 'チーム名を編集';
  @override
  String get editNameHint => '変更後の名前はメンバー全員に表示されます。';
  @override
  String get saveChanges => '変更を保存';
  @override
  String get nameChanged => 'チーム名を変更しました';
  @override
  String get newTeam => '新規作成';
  @override
  String get newTeamTitle => 'チームを新規作成';
  @override
  String get newTeamHint => '作成後、新しいチームに切り替わります。';
  @override
  String get create => 'チームを作成';
  @override
  String get creating => '作成中…';
  @override
  String get creationFailed => 'チームを作成できませんでした。';
  @override
  String get tryAgain => 'もう一度試す';
  @override
  String get created => 'チームを作成しました';
  @override
  String get selectionSaveFailed => '選択したチームをこの端末に保存できませんでした。';
  @override
  String get noTeams => 'まだチームに所属していません。';
  @override
  String get editTeam => 'チーム編集';
  @override
  String get createTeam => 'チーム作成';
  @override
  String get teamName => 'チーム名';
  @override
  String get newTeamName => '新しいチーム名';
  @override
  String get selectTeam => 'チームを選択';
  @override
  String get selectTeamLabel => 'チーム';
  @override
  String get connectGitHub => 'GitHubと連携';
  @override
  String get gitHubConnectionFailed => 'GitHub連携を開始できませんでした。もう一度お試しください。';
  @override
  String get gitHubConnectionVerified => 'GitHub認証を確認しました。チームへの連携はまだ確定していません。';
  @override
  String get gitHubConnectionCandidates => '連携するGitHubリポジトリ';
  @override
  String get gitHubConnectionAccountScope =>
      'OpenCIをインストール済みで、あなたがWrite以上の権限を持つリポジトリです。選択したリポジトリだけをこのチームに連携します。';
  @override
  String get gitHubConnectionNoCandidates =>
      'このチームに連携できるGitHubリポジトリが見つかりませんでした。';
  @override
  String get gitHubConnectionMissingAccount =>
      '対象が表示されない場合は、OpenCIが対象リポジトリにアクセスできる状態でインストールされていることと、あなたのGitHubアカウントにWrite以上の権限があることを確認し、再度「GitHubと連携」を押してください。他のOpenCIチームに連携済みのリポジトリは表示されません。';
  @override
  String get gitHubAppInstallation => 'GitHub Appのインストール・設定を開く';
  @override
  String get gitHubAppInstallationUrlUnavailable =>
      'GitHub Appの案内リンクを利用できません。OpenCIサーバーの管理者に設定を確認してください。';
  @override
  String get gitHubAppInstallationOpenFailed =>
      'GitHub Appのページを開けませんでした。もう一度お試しください。';
  @override
  String gitHubConnectionTeam({required Object name}) => '連携するチーム: ${name}';
  @override
  String get gitHubConnectionConfirm => '連携を確定';
  @override
  String get gitHubConnectionConfirming => '連携中…';
  @override
  String get gitHubConnectionCompleted => 'GitHubとの連携が完了しました';
  @override
  String get gitHubConnectionConfirmFailed =>
      'GitHub連携の完了を確認できませんでした。もう一度お試しください。';
  @override
  String get gitHubConnectionCancelled => 'GitHubの認可がキャンセルされました。';
  @override
  String get gitHubConnectionRestartRequired =>
      '連携を再開できませんでした。この画面を閉じて、チーム画面からもう一度お試しください。';
  @override
  String get gitHubConnectionCheckFailed =>
      'GitHub連携の確認に失敗しました。この画面を閉じて、もう一度お試しください。';
  @override
  String get enterTeamName => 'チーム名を入力してください';
  @override
  String get createdSuccess => 'チームが作成されました';
  @override
  String get updatedSuccess => 'チーム名が更新されました';
  @override
  String get selectedSuccess => 'チームが選択されました';
  @override
  String get inviteTitle => 'チームメンバーを招待';
  @override
  String get inviteMember => 'メンバーを招待';
  @override
  String get inviteHint => 'GenuineCIでメール認証済みの人を招待できます。';
  @override
  String get reviewInvite => '招待内容を確認';
  @override
  String get confirmAdd => 'メンバーを追加しますか？';
  @override
  String accessAfterAdd({required Object teamName}) =>
      '追加後すぐに「${teamName}」にアクセスできます。';
  @override
  String get addMember => '追加する';
  @override
  String get memberAdded => 'メンバーを追加しました';
  @override
  String get invalidAddress => 'メールアドレスの形式を確認してください';
  @override
  String get alreadyMember => 'このユーザーはすでにメンバーです';
  @override
  String get backToMembers => 'メンバー一覧に戻る';
  @override
  String get unregisteredEmail => 'このアドレスは未登録です';
  @override
  String get registrationHint => '相手にGenuineCIへの登録を依頼し、登録後にもう一度招待してください。';
  @override
  String get unverifiedEmail => 'メール認証が完了していません';
  @override
  String get verificationHint => '相手にメール認証を依頼し、認証後にもう一度招待してください。';
  @override
  String get memberLoadFailed => 'メンバーを読み込めませんでした。';
  @override
  String get inviteEmail => 'メールアドレス';
  @override
  String get enterEmail => 'メールアドレスを入力してください';
  @override
  String get addedSuccess => 'メンバーをチームに追加しました';
  @override
  String get removeMember => 'メンバーを削除';
  @override
  String removeMemberConfirm({
    required Object name,
    required Object teamName,
  }) => '「${name}」を「${teamName}」から削除しますか？';
  @override
  String get removedSuccess => 'メンバーをチームから削除しました';
  @override
  String get accessDenied => 'チームにアクセスできません。ログインと接続先を確認してください。';
  @override
  String get memberAlreadyAdded => 'このユーザーはすでにチームのメンバーです。';
  @override
  String get memberNotRegistered => '追加するユーザーは先にDashboardへ登録してください。';
  @override
  String get memberEmailNotVerified =>
      '追加するユーザーのメールアドレスが未確認です。本人にDashboardの「設定」→「アカウント」でメール確認を済ませてもらい、もう一度追加してください。';
  @override
  String get memberUnavailable => 'このアカウントは利用できません。';
  @override
  String get enterValidEmail => '有効なメールアドレスを入力してください。';
  @override
  String get operationFailed => 'チームの操作に失敗しました。もう一度お試しください。';
  @override
  String get members => 'メンバー';
  @override
  String membersCount({required num count}) =>
      (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('ja'))(
        count,
        other: '${count}人のメンバー',
      );
  @override
  String get you => 'あなた';
  @override
  String get noEmail => 'メールなし';
  @override
  String get deleteTeam => 'チーム削除';
  @override
  String get deleteSelectedTeam => 'チームを削除';
  @override
  String get deleteTeamTitle => 'チームを削除しますか？';
  @override
  String deleteTeamWarning({required Object teamName}) =>
      '「${teamName}」を削除すると、メンバー全員がこのチームにアクセスできなくなります。この操作は取り消せません。';
  @override
  String get confirmDeletion => '削除する';
  @override
  String get teamDeleted => 'チームを削除しました';
  @override
  String get lastTeamTitle => '最後のチームです';
  @override
  String deleteTeamConfirm({required Object teamName}) =>
      '本当に「${teamName}」を削除しますか？この操作は元に戻せません。このチームに関連するすべてのワークフロー、シークレット、環境変数が完全に削除されます。';
  @override
  String get deletedSuccess => 'チームが削除されました';
  @override
  String get cannotDeleteLastTeam => '最後のチームは削除できません。先に別のチームを作成してください。';
}

// Path: logs
class _Translations$logs$ja extends Translations$logs$en {
  _Translations$logs$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get builds => 'ビルド';
  @override
  String get emptyBuilds => 'ビルドはまだありません';
  @override
  String get queued => '待機中';
  @override
  String get running => '実行中';
  @override
  String get succeeded => '成功';
  @override
  String get failed => '失敗';
  @override
  String get cancelled => 'キャンセル済み';
  @override
  String get skipped => 'スキップ';
  @override
  String get timedOut => 'タイムアウト';
  @override
  String get cancelBuild => 'ビルドをキャンセル';
  @override
  String get cancelling => 'キャンセル中…';
  @override
  String step({required Object number}) => 'ステップ ${number}';
  @override
  String exitCode({required Object code}) => '終了コード ${code}';
  @override
  String get older => '前のログ';
  @override
  String get newer => '次のログ';
  @override
  String get latest => '最新のログ';
  @override
  String get title => 'CI/CDログ';
  @override
  String get empty => 'アクティブなCI/CDログはありません';
  @override
  String loadFailed({required Object error}) => 'ログの取得中にエラーが発生しました: ${error}';
  @override
  String get jobNotFound => 'ビルドジョブが見つかりません';
  @override
  String get detailTitle => '実行ログ';
  @override
  String get openPreview => 'プレビューを開く';
  @override
  String previewExpiresAt({required Object date}) => '有効期限 ${date}';
  @override
  String get copyAll => '全体のログをコピー';
  @override
  String get nothingToCopy => 'コピーするログがありません';
  @override
  String get copiedAll => '全体のログをクリップボードにコピーしました';
  @override
  String copyFailed({required Object error}) => 'ログのコピーに失敗しました: ${error}';
  @override
  String get noSteps => 'ログステップがありません';
  @override
  String get failureReason => 'ビルドの失敗理由';
  @override
  String get unavailable => 'ログがありません。保存期間を過ぎたログと移行前のログは表示されません。';
  @override
  String get copy => 'ログをコピー';
  @override
  String get copied => 'ログをクリップボードにコピーしました';
  @override
  String durationMinutesSeconds({
    required Object minutes,
    required Object seconds,
  }) => '${minutes}分${seconds}秒';
  @override
  String durationSeconds({required Object seconds}) => '${seconds}秒';
  @override
  String get retryJob => '再実行';
  @override
  String get retrySubmitting => '送信中…';
  @override
  String get retryRequested => '受付済み';
  @override
  String get retryQueued => '再実行を受け付けました。';
  @override
  String get retryFailed => '再実行の受付を確認できませんでした。最新の状態を確認してから、もう一度お試しください。';
  @override
  String get retryWaiting => '再実行の開始を待っています。開始するとログが自動で表示されます。';
  @override
  String get retryWaitingPreviousLogs =>
      '再実行の開始を待っています。前回のログを表示中です。新しい実行が始まると自動で切り替わります。';
  @override
  String get history => '実行履歴';
  @override
  String get recent => '最近の実行';
  @override
  String get earlier => 'これまでの実行';
  @override
  String get usage => '利用状況';
  @override
  String get live => 'ライブ';
  @override
  String get expand => '全画面で表示';
  @override
  String get expandAll => 'すべて展開';
  @override
  String get collapseAll => 'すべて閉じる';
  @override
  String stepCount({required Object count}) => '${count}ステップ';
  @override
  String get search => '表示中のログを検索';
  @override
  String get noMatches => '一致するログがありません';
}

// Path: billing
class _Translations$billing$ja extends Translations$billing$en {
  _Translations$billing$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get title => '利用状況と料金';
  @override
  String get signInRequired => 'Cloudにサインインすると、このページを利用できます。';
  @override
  String get teamLoadFailed => 'チームを読み込めませんでした。';
  @override
  String get teamAccessDenied => 'このチームにアクセスできません。ダッシュボードでチームを確認してください。';
  @override
  String get disabled => '現在、この接続先では課金機能を利用できません。';
  @override
  String get returnedFromStripe =>
      'Stripeから戻りました。変更の反映には時間がかかることがあります。反映されない場合は「再読み込み」を押してください。';
  @override
  String get ciAvailable => 'CIを利用できます';
  @override
  String get monthlyPostpaid => 'CIの月次後払い';
  @override
  String get monthlyExplanation =>
      '1分あたりの税込料金はmacOSが1円、試験提供中のLinuxが0.1円です。月の合計料金の1円未満を切り捨て、翌月に登録カードで自動決済します。';
  @override
  String get continueCardSetup => 'カード登録を続ける';
  @override
  String get setupCard => '支払い方法を登録';
  @override
  String get cardRegistered => '後払い用のカードは登録済みです。';
  @override
  String get setCardInPortal => '「支払い方法・請求履歴を開く」から請求用のカードを設定してください。';
  @override
  String get openPortal => '支払い方法・請求履歴を開く';
  @override
  String monthlyUsage({required Object month}) => '今月の利用状況（${month}）';
  @override
  String minutes({required Object minutes}) => '利用時間 ${minutes}分';
  @override
  String estimatedAmount({required Object amount}) => '税込見込額 ${amount}円';
  @override
  String nextInvoiceDate({required Object date}) => '次回請求予定日 ${date}（日本時間）';
  @override
  String get usdExplanation => 'USDでの請求額は、月締め時に円建ての利用料を換算して確定します。';
  @override
  String get usageUnavailable => '今月の利用額を取得できませんでした。「再読み込み」で再度確認できます。';
  @override
  String get openingStripe => 'Stripeを開く準備をしています…';
  @override
  String get consentTitle => '月次後払いに同意しますか？';
  @override
  String consentMessage({required Object teamName}) =>
      'チーム「${teamName}」のCIの通常料金は1分1円（税込）です。試験提供中のLinuxには1分0.1円（税込）の割引料金を適用します。利用料は翌月に登録カードから自動決済します。カード登録時の利用料は0円です。';
  @override
  String get agreeAndContinue => '同意してStripeへ';
  @override
  String get paymentRequired => 'CIを開始するには、このチームの請求用カードを登録してください。';
  @override
  String get paymentPending => 'カード登録の完了を待っています。';
  @override
  String get ciUnavailable => '現在、CIを開始できません。時間をおいて再読み込みしてください。';
  @override
  String get authenticationRequired => 'もう一度サインインしてください。';
  @override
  String get forbidden => 'このチームの課金情報にアクセスできません。';
  @override
  String get cardConsentRequired => '最新の料金条件を読み込み直して、もう一度同意してください。';
  @override
  String get contextChanged => '接続先またはアカウントが変わりました。画面を開き直してください。';
  @override
  String get subscriptionExists =>
      'このチームには有効な Stripe の定期契約があります。チームを削除する前に契約を終了してください。';
  @override
  String get checkoutPending => '決済を確認しています。時間をおいて再読み込みしてください。';
  @override
  String get customerMissing => '管理できる請求アカウントがありません。再読み込みしてください。';
  @override
  String get launchFailed => 'Stripeを開けませんでした。もう一度お試しください。';
  @override
  String get operationFailed => '課金処理を完了できませんでした。時間をおいてもう一度お試しください。';
  @override
  String get hint => '利用料・支払い方法';
  @override
  String get estimateLabel => '税込見込額';
  @override
  String estimateValue({required Object amount}) => '${amount}円';
  @override
  String get breakdown => '料金の内訳';
  @override
  String get timeLabel => '課金対象の利用時間';
  @override
  String timeValue({required Object minutes}) => '${minutes}分';
}

// Path: language
class _Translations$language$ja extends Translations$language$en {
  _Translations$language$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get label => '言語 / Language';
  @override
  String get system => '端末の設定に合わせる';
  @override
  String get saveFailed => '言語設定を保存できませんでした。もう一度お試しください。';
}

// Path: flowEditor
class _Translations$flowEditor$ja extends Translations$flowEditor$en {
  _Translations$flowEditor$ja._(TranslationsJa root)
    : this._root = root,
      super.internal(root);

  final TranslationsJa _root; // ignore: unused_field

  // Translations
  @override
  String get create => 'フローを作成';
  @override
  String get drafts => 'チームの下書き';
  @override
  String get selectRepo => 'リポジトリを選択';
  @override
  String get draftLoadFailed => '下書きを取得できませんでした。';
  @override
  String get recent => '最近実行したフロー';
  @override
  String get name => 'フロー名';
  @override
  String get path => 'ファイルの保存先';
  @override
  String get pathHint =>
      '既存のフォルダに合わせてください。genuineci/ を作ると openci/ のフローは読み込まれなくなります。';
  @override
  String get pathError => 'genuineci/ または openci/ 配下の有効な .dart ファイル名を指定してください。';
  @override
  String get branch => '対象ブランチ';
  @override
  String get branchError => '英数字と . _ / - で有効なブランチ名を入力してください。';
  @override
  String get nameError => '1〜64文字の名前を入力してください。';
  @override
  String get details => 'フローの設定';
  @override
  String get save => '下書きを保存';
  @override
  String get saved => '保存済み';
  @override
  String get conflict =>
      '同じパスの下書きが既にあるか、他のメンバーが変更しました。コードをコピーしてから一覧を再読み込みしてください。';
  @override
  String get deleteDraft => '下書きを削除';
  @override
  String get deleteHint => 'チームの下書きを削除します。GitHubのファイルはそのまま残ります。';
  @override
  String get discardTitle => '変更を破棄しますか？';
  @override
  String get discardHint => '保存していない変更は失われます。';
  @override
  String get discard => '破棄';
  @override
  String get diagram => 'フロー';
  @override
  String get code => 'コード';
  @override
  String get copy => 'コードをコピー';
  @override
  String get copied => 'コードをコピーしました。';
  @override
  String get publishHint =>
      'リポジトリのルートで flutter pub add --dev openci_workflow を実行し、上のファイルと依存関係をPRに含めます。マージ前に実行権限とブランチを確認してください。';
  @override
  String get openRepo => 'GitHubで開く';
  @override
  String get draftHint => '下書きはチームで共有されます。GitHubへの反映手順は「コード」で確認できます。';
  @override
  String get push => 'プッシュ時';
  @override
  String get pr => 'プルリクエスト時';
  @override
  String get noSteps => '実行しない';
  @override
  String get emptySteps => 'ステップを追加すると、このイベントで実行されます。';
  @override
  String get addStep => 'ステップを追加';
  @override
  String get remove => 'ステップを削除';
  @override
  String get up => '上へ移動';
  @override
  String get down => '下へ移動';
  @override
  String get lastStep => 'フローには1つ以上のステップが必要です。';
  @override
  String get mac => 'iOSを含むため、このフローはすべてmacOSで実行されます。';
  @override
  String get format => 'フォーマットの確認';
  @override
  String get analyze => '静的解析';
  @override
  String get test => '単体テスト';
  @override
  String get apk => 'Android ビルド（APK）';
  @override
  String get web => 'Web ビルド';
  @override
  String get ios => 'iOS ビルド（署名なし）';
  @override
  String get ai => 'AIで編集';
  @override
  String get update => 'フローを更新';
  @override
  String get request => '変更したいこと';
  @override
  String get example => 'PRに静的解析と単体テストを追加';
  @override
  String get webExample => 'プッシュ時にWebビルドを追加';
  @override
  String get current => '現在の設定';
  @override
  String get share =>
      '変更の依頼文、対象ブランチ、イベントごとのステップをGoogle Geminiに送ります。認証情報やソースコードを入力しないでください。';
  @override
  String get ask => '送信して変更案を確認';
  @override
  String get manual => '手動で編集';
  @override
  String get thinking => '変更案を作成中…';
  @override
  String get review => '変更点を確認';
  @override
  String get apply => '下書きに適用';
  @override
  String get tryAgain => '依頼内容を変更';
  @override
  String get unchanged => '変更しないもの';
  @override
  String get aiError => '変更案を取得できませんでした。再試行するか手動で編集してください。';
  @override
  String get unavailable => 'AI編集は未設定です。管理者に設定を依頼するか、手動で編集してください。';
  @override
  String get quota => '本日のAI利用上限に達しました。手動で編集できます。';
  @override
  String get unsupported => 'この依頼には対応できません。対象ブランチやステップの変更を指定してください。';
  @override
  String get noChanges => '現在の設定と同じです。依頼内容を変更してください。';
  @override
  String get applyHint => '適用後も確認してから保存できます。GitHubのファイルは変更されません。';
}

/// The flat map containing all translations for locale <ja>.
/// Only for edge cases! For simple maps, use the map function of this library.
///
/// The Dart AOT compiler has issues with very large switch statements,
/// so the map is split into smaller functions (512 entries each).
extension on TranslationsJa {
  dynamic _flatMapFunction(String path) {
    return switch (path) {
      'common.save' => '保存',
      'common.cancel' => 'キャンセル',
      'common.delete' => '削除',
      'common.close' => '閉じる',
      'common.error' => ({required Object error}) => 'エラー: ${error}',
      'common.invite' => '招待',
      'common.retry' => '再試行',
      'common.loading' => '読み込み中...',
      'common.errorOccurred' => 'エラーが発生しました',
      'common.reload' => '再読み込み',
      'common.networkFailed' => '接続できませんでした。ネットワークを確認して、もう一度お試しください。',
      'common.operationFailed' => '操作を完了できませんでした。もう一度お試しください。',
      'auth.signInSubtitle' => 'アカウントにサインイン',
      'auth.otpTeamHint' => '6桁の認証コードをメールで送ります。\n認証が完了するとチームを作成します。',
      'auth.email' => 'メールアドレス',
      'auth.login' => 'サインイン',
      'auth.termsOfService' => '利用規約',
      'auth.operationFailed' => '認証を完了できませんでした。もう一度お試しください。',
      'auth.createAccount' => 'アカウントを作成',
      'auth.register' => 'アカウント登録',
      'auth.welcomeBack' => 'おかえりなさい',
      'auth.signInHint' => '登録したメールアドレスに\n6桁の認証コードを送ります。',
      'auth.switchToLogin' => '登録済みの方はサインイン',
      'auth.switchToRegister' => '初めての方はアカウント登録',
      'auth.termsAgreement' => ({required Object terms}) => '${terms}に同意する',
      'auth.enterCode' => '認証コードを入力',
      'auth.codeSent' => '6桁のコードを次のアドレスに送りました。',
      'auth.changeEmail' => '変更',
      'auth.verifyRegistration' => '認証して登録',
      'auth.codeExpiry' => 'コードの有効期限は送信から10分です。',
      'auth.invalidCode' => 'コードが違うか、有効期限が切れています。',
      'auth.codeResent' => '新しいコードを送りました。10分間有効です。',
      'auth.resendCode' => 'コードを再送',
      'auth.checkInbox' => '受信トレイをご確認ください',
      'secrets.management' => 'シークレット管理',
      'secrets.managementHint' => 'KeyとValueの追加・編集・削除',
      'secrets.emptyTitle' => 'まだシークレットがありません',
      'secrets.emptyHint' => 'APIキーやトークンを保存すると、チームのフローからKeyで参照できます。',
      'secrets.today' => '今日 更新',
      'secrets.yesterday' => '昨日 更新',
      'secrets.daysAgo' => ({required Object days}) => '${days}日前に更新',
      'secrets.addTitle' => 'シークレットを追加',
      'secrets.editTitle' => 'シークレットを編集',
      'secrets.add' => '追加する',
      'secrets.save' => '変更を保存',
      'secrets.enterKey' => 'Keyを入力',
      'secrets.keyHint' => 'チーム内で重複しない名前（例：DEPLOY_TOKEN）',
      'secrets.editKeyHint' => 'フローから参照する名前です。',
      'secrets.renameHint' => 'Keyを変更したら、フローの参照名も更新してください。',
      'secrets.teamAccessHint' =>
        'チームの全リポジトリで、プッシュやPRで実行するフローに値を渡します。フォークからのPRには渡しません。',
      'secrets.pasteHint' => '複数行のValueは右の貼り付けボタンを使ってください。',
      'secrets.pasted' => '複数行のValueを貼り付けました。変更するにはクリアしてください。',
      'secrets.keySuggestions' => 'Keyの候補',
      'secrets.duplicateKey' => 'このKeyはすでに使われています。',
      'secrets.teamLimit' =>
        'チームのシークレットの上限を超えます。Keyの数、値の合計サイズ、行数のいずれかを減らしてください。',
      'secrets.invalidKey' =>
        '先頭は英字か _ にしてください。英数字と _ - . が使えます（最大255文字）。予約名は使えません。',
      'secrets.clear' => 'すべて消去',
      'secrets.done' => '完了',
      'secrets.valueHint' => '保存後はValueを再表示できません。',
      'secrets.newValue' => '新しいValue（任意）',
      'secrets.keepValue' => '空欄のままなら、現在のValueを維持します。',
      'secrets.replaceValue' => '保存すると、現在のValueを上書きします。',
      'secrets.invalidValue' => 'Valueは1〜65,536バイトで入力してください。',
      'secrets.deleteSecret' => 'シークレットを削除',
      'secrets.deleteTitle' => '削除しますか？',
      'secrets.deleteWarning' =>
        ({required Object name}) =>
            '「${name}」を削除すると、このKeyを使うフローが失敗する可能性があります。削除は取り消せません。',
      'secrets.noSecrets' => 'シークレットが見つかりません',
      'secrets.addSecret' => 'シークレット追加',
      'secrets.editSecret' => 'シークレット編集',
      'secrets.secretName' => 'シークレット名',
      'secrets.secretValue' => 'シークレット値',
      'secrets.newSecretValue' => '新しいシークレット値（空欄で現在の値を維持）',
      'secrets.enterSecretName' => 'シークレット名を入力してください',
      'secrets.enterSecretValue' => 'シークレット値を入力してください',
      'secrets.adding' => 'シークレットを追加中...',
      'secrets.addedSuccess' => 'シークレットが追加されました',
      'secrets.updatedSuccess' => 'シークレットが更新されました',
      'secrets.inputModeText' => 'テキスト',
      'secrets.inputModeFile' => 'ファイル',
      'secrets.uploadFile' => 'ファイルをアップロード',
      'secrets.orUploadFile' => 'クリックしてファイルを選択',
      'secrets.enterValueOrUpload' => '値を入力するかファイルをアップロードしてください',
      'secrets.lastUpdated' => '最終更新',
      'secrets.viewSecretValue' => '値を表示',
      'secrets.secretValueTitle' => 'シークレット値',
      'secrets.secretValueLoading' => 'シークレット値を読み込み中',
      'secrets.copySecretValue' => '値をコピー',
      'secrets.copiedSecretValue' => 'シークレット値をコピーしました',
      'secrets.title' => 'シークレット',
      'secrets.loading' => 'シークレットを読み込み中',
      'secrets.fileLoaded' => 'ファイル読み込み済み',
      'secrets.keepCurrentValue' => '値を空欄にすると現在のシークレットを維持します',
      'secrets.codeSigningTitle' => 'iOSコード署名',
      'secrets.certificateExplanation' => 'iOSビルド用の証明書秘密鍵を生成します。自動コード署名に必要です。',
      'secrets.certificateGenerated' => '証明書秘密鍵を生成しました',
      'secrets.generateCertificate' => '証明書秘密鍵を生成',
      'secrets.signInRequired' => 'シークレットを管理するにはログインしてください。',
      'secrets.contextChanged' => 'アカウントまたはチームが変わりました。もう一度お試しください。',
      'secrets.invalidInput' => 'シークレットの名前と値を確認してください。',
      'secrets.notFound' => 'シークレットが見つかりません。再読み込みしてください。',
      'secrets.deleteConfirm' => 'このシークレットを削除しますか？',
      'secrets.deletedSuccess' => 'シークレットを削除しました',
      'settings.title' => '設定',
      'settings.preferences' => '環境設定',
      'settings.emailVerification' => 'メールアドレスの確認',
      'settings.emailVerified' => '確認済み',
      'settings.emailVerificationRequired' =>
        '他のチームに参加するにはメールアドレスの確認が必要です。確認メール内のリンクを開いてください。',
      'settings.sendVerificationEmail' => '認証コードを送信',
      'settings.refreshEmailVerification' => '確認状態を更新',
      'settings.verificationEmailSent' => '確認メールを送信しました。受信トレイを確認してください。',
      'settings.emailStillUnverified' => 'まだ確認できていません。確認メール内のリンクを開いてください。',
      'settings.emailVerificationFailed' => 'メール確認の操作に失敗しました。もう一度お試しください。',
      'settings.emailVerificationRateLimited' => '操作が多すぎます。しばらく待ってからお試しください。',
      'settings.returnToCloud' => 'OpenCI Cloudに戻す',
      'settings.appVersion' => 'アプリバージョン',
      'settings.logout' => 'サインアウト',
      'settings.logoutSuccess' => 'ログアウトしました',
      'settings.logoutFailed' =>
        ({required Object error}) => 'ログアウトに失敗: ${error}',
      'settings.deleteAccount' => 'アカウント削除',
      'settings.deleteConfirmTitle' => 'アカウント削除',
      'settings.deleteConfirmMessage' =>
        '本当にアカウントを削除しますか？この操作は元に戻せません。すべてのデータが完全に削除されます。',
      'settings.deleteSuccess' => 'アカウントが削除されました',
      'settings.noUserSignedIn' => '現在サインインしているユーザーがいません',
      'settings.requiresRecentLogin' => 'アカウンを削除する前に、一度ログアウトしてから再度ログインしてください',
      'settings.deleteFailed' =>
        ({required Object error}) => 'アカウントの削除に失敗: ${error}',
      'settings.manageBilling' => '課金を管理',
      'settings.billingDescription' => 'チームの利用状況・請求履歴・支払い方法',
      'settings.teamSection' => 'カンバン',
      'settings.account' => 'アカウント',
      'settings.logoutDescription' => '現在のアカウントからサインアウト',
      'settings.teamLoadFailed' => 'チーム情報を読み込めませんでした',
      'settings.flows' => 'フロー',
      'settings.repositories' => 'フローとリポジトリ',
      'settings.connections' => '接続',
      'settings.services' => 'サービスとシークレット',
      'settings.appAccount' => 'アプリとアカウント',
      'settings.confirmLogout' => 'サインアウトしますか？',
      'settings.logoutHint' => 'サインアウトしても、チームの接続と実行中のフローはそのまま維持されます。',
      'settings.flowHint' => 'フローの作成・編集と実行結果',
      'settings.connectionHint' => 'GitHubと連携すると、このチームのフローを確認できます。',
      'githubApp.title' => 'GitHub連携',
      'githubApp.connect' => 'GitHubと連携',
      'githubApp.intro' => 'GitHubで認証し、ビルドやテストに使う\nリポジトリを1つ選びます。',
      'githubApp.team' => '連携先のチーム',
      'githubApp.switchTeam' => 'チームの管理・切り替え',
      'githubApp.signIn' => 'GitHubで認証する',
      'githubApp.seeAccess' => '必要なアクセス権を確認',
      'githubApp.free' => '初月の無料枠',
      'githubApp.minutes' => 'macOS 100分 ・ Linux 1,000分',
      'githubApp.freeDetails' =>
        'ホステッド版では登録日から1か月間、OSごとに無料枠が適用されます。セルフホスト環境の利用条件は管理者にご確認ください。',
      'githubApp.setup' => '初回セットアップ',
      'githubApp.flow' => 'フローを作成',
      'githubApp.test' => '接続と初回テスト',
      'githubApp.required' => '必要なアクセス権',
      'githubApp.allow' => 'GitHubで許可すること',
      'githubApp.allowBody' => 'ビルドやテストに使うコードを、OpenCI が扱えるようにします。',
      'githubApp.read' => 'コードの読み取り',
      'githubApp.readBody' => 'アプリの構成やテストを検出し、ビルドを実行します。',
      'githubApp.write' => 'コードの書き込み',
      'githubApp.writeBody' => '承認した修正のブランチやプルリクエストを作成します。',
      'githubApp.scope' => 'GitHub App の設定で、アクセスを許可するリポジトリを指定できます。',
      'githubApp.back' => '戻る',
      'githubApp.waiting' => 'GitHubで認証中',
      'githubApp.renewing' => 'GitHubで再認証中',
      'githubApp.returnHint' => 'GitHubで認証が完了すると、\n自動でアプリに戻ります。',
      'githubApp.cancelAuth' => '認証をキャンセル',
      'githubApp.cancelled' => '認証をキャンセルしました',
      'githubApp.noChange' => '連携内容は変更されていません。',
      'githubApp.again' => 'もう一度GitHubで認証する',
      'githubApp.goBack' => '元の画面に戻る',
      'githubApp.choose' => 'リポジトリを選択',
      'githubApp.chooseBody' => 'このチームで使うリポジトリを1つ選びます。',
      'githubApp.verified' => 'GitHubで認証済み',
      'githubApp.branch' => ({required Object branch}) => 'ブランチ ・ ${branch}',
      'githubApp.missing' => 'リポジトリが見つからないとき',
      'githubApp.detect' =>
        'このリポジトリに push できる人は、CI でチームの共有 Secrets を利用できます。ビルドには料金が発生する場合があります。',
      'githubApp.link' => '連携して CI を許可',
      'githubApp.repoAccess' => 'リポジトリのアクセス権',
      'githubApp.settings' => 'GitHub App の設定',
      'githubApp.checkSettings' => 'OpenCI に対象のリポジトリへのアクセスが許可されているか確認します。',
      'githubApp.yourAccess' => '自分の権限',
      'githubApp.checkWrite' => '認証したアカウントに書き込み権限が必要です。',
      'githubApp.otherTeam' => 'ほかのチームとの連携',
      'githubApp.checkTeam' => '別のチームに連携済みのリポジトリは選べません。',
      'githubApp.openSettings' => 'GitHub App の設定を開く',
      'githubApp.changeAllowed' => '許可するリポジトリを変更',
      'githubApp.reload' => '一覧を更新',
      'githubApp.switchAccount' => '別のアカウントで認証',
      'githubApp.connected' => '連携済み',
      'githubApp.repository' => 'GitHub リポジトリ',
      'githubApp.manage' => '連携の管理',
      'githubApp.update' => '連携を更新',
      'githubApp.updateHint' => 'GitHubで再認証して権限を確認',
      'githubApp.change' => 'アクセス権を変更',
      'githubApp.another' => '別のリポジトリを連携',
      'githubApp.pick' => 'チームに連携するリポジトリを選択',
      'githubApp.noAccess' => 'リポジトリにアクセスできないとき',
      'githubApp.denied' => 'リポジトリにアクセスできません',
      'githubApp.accessHelp' => 'アクセスできないとき',
      'githubApp.accessBody' => 'リポジトリの権限や連携先を確認してから、もう一度認証してください。',
      'githubApp.renew' => 'GitHubで再認証する',
      'githubApp.changeTitle' => 'アクセス権の変更',
      'githubApp.onGitHub' => 'GitHubでアクセス権を変更',
      'githubApp.changeBody' => 'GitHub App の設定で、OpenCI にアクセスを許可するリポジトリを選びます。',
      'githubApp.selectAndSave' => '対象のリポジトリを選択し、「Save」で保存します。',
      'githubApp.returnApp' => 'OpenCI に戻る',
      'githubApp.reauthorizeHint' => '変更を反映するため、GitHubでもう一度認証します。',
      'githubApp.approval' => '組織の設定によっては、管理者の承認が必要です。',
      'githubApp.apply' => '再認証して変更を反映',
      'githubApp.confirm' => '連携を更新しますか？',
      'githubApp.authorized' => 'GitHubで再認証しました',
      'githubApp.checked' => 'アクセス権を確認しました。',
      'githubApp.same' => '連携先のチームとリポジトリは変わりません。',
      'githubApp.updated' => '連携を更新しました',
      'githubApp.linked' => 'リポジトリを連携しました',
      'githubApp.ready' => 'ビルドとテストを設定できます。',
      'githubApp.run' => 'ビルドとテストを実行できます。',
      'githubApp.open' => '連携の管理を開く',
      'githubApp.returnManage' => '連携の管理に戻る',
      'githubApp.done' => '完了',
      'githubApp.entry' => '連携の更新・アクセス権の変更',
      'githubApp.loadFailed' => 'GitHubの連携情報を取得できませんでした。',
      'githubApp.failed' => 'GitHubの認証に失敗しました',
      'team.myTeams' => '所属チーム',
      'team.management' => 'チーム管理',
      'team.settings' => 'チーム設定',
      'team.initialName' => ({required Object name}) => '${name} のチーム',
      'team.editName' => 'チーム名を編集',
      'team.editNameHint' => '変更後の名前はメンバー全員に表示されます。',
      'team.saveChanges' => '変更を保存',
      'team.nameChanged' => 'チーム名を変更しました',
      'team.newTeam' => '新規作成',
      'team.newTeamTitle' => 'チームを新規作成',
      'team.newTeamHint' => '作成後、新しいチームに切り替わります。',
      'team.create' => 'チームを作成',
      'team.creating' => '作成中…',
      'team.creationFailed' => 'チームを作成できませんでした。',
      'team.tryAgain' => 'もう一度試す',
      'team.created' => 'チームを作成しました',
      'team.selectionSaveFailed' => '選択したチームをこの端末に保存できませんでした。',
      'team.noTeams' => 'まだチームに所属していません。',
      'team.editTeam' => 'チーム編集',
      'team.createTeam' => 'チーム作成',
      'team.teamName' => 'チーム名',
      'team.newTeamName' => '新しいチーム名',
      'team.selectTeam' => 'チームを選択',
      'team.selectTeamLabel' => 'チーム',
      'team.connectGitHub' => 'GitHubと連携',
      'team.gitHubConnectionFailed' => 'GitHub連携を開始できませんでした。もう一度お試しください。',
      'team.gitHubConnectionVerified' => 'GitHub認証を確認しました。チームへの連携はまだ確定していません。',
      'team.gitHubConnectionCandidates' => '連携するGitHubリポジトリ',
      'team.gitHubConnectionAccountScope' =>
        'OpenCIをインストール済みで、あなたがWrite以上の権限を持つリポジトリです。選択したリポジトリだけをこのチームに連携します。',
      'team.gitHubConnectionNoCandidates' =>
        'このチームに連携できるGitHubリポジトリが見つかりませんでした。',
      'team.gitHubConnectionMissingAccount' =>
        '対象が表示されない場合は、OpenCIが対象リポジトリにアクセスできる状態でインストールされていることと、あなたのGitHubアカウントにWrite以上の権限があることを確認し、再度「GitHubと連携」を押してください。他のOpenCIチームに連携済みのリポジトリは表示されません。',
      'team.gitHubAppInstallation' => 'GitHub Appのインストール・設定を開く',
      'team.gitHubAppInstallationUrlUnavailable' =>
        'GitHub Appの案内リンクを利用できません。OpenCIサーバーの管理者に設定を確認してください。',
      'team.gitHubAppInstallationOpenFailed' =>
        'GitHub Appのページを開けませんでした。もう一度お試しください。',
      'team.gitHubConnectionTeam' =>
        ({required Object name}) => '連携するチーム: ${name}',
      'team.gitHubConnectionConfirm' => '連携を確定',
      'team.gitHubConnectionConfirming' => '連携中…',
      'team.gitHubConnectionCompleted' => 'GitHubとの連携が完了しました',
      'team.gitHubConnectionConfirmFailed' =>
        'GitHub連携の完了を確認できませんでした。もう一度お試しください。',
      'team.gitHubConnectionCancelled' => 'GitHubの認可がキャンセルされました。',
      'team.gitHubConnectionRestartRequired' =>
        '連携を再開できませんでした。この画面を閉じて、チーム画面からもう一度お試しください。',
      'team.gitHubConnectionCheckFailed' =>
        'GitHub連携の確認に失敗しました。この画面を閉じて、もう一度お試しください。',
      'team.enterTeamName' => 'チーム名を入力してください',
      'team.createdSuccess' => 'チームが作成されました',
      'team.updatedSuccess' => 'チーム名が更新されました',
      'team.selectedSuccess' => 'チームが選択されました',
      'team.inviteTitle' => 'チームメンバーを招待',
      'team.inviteMember' => 'メンバーを招待',
      'team.inviteHint' => 'GenuineCIでメール認証済みの人を招待できます。',
      'team.reviewInvite' => '招待内容を確認',
      'team.confirmAdd' => 'メンバーを追加しますか？',
      'team.accessAfterAdd' =>
        ({required Object teamName}) => '追加後すぐに「${teamName}」にアクセスできます。',
      'team.addMember' => '追加する',
      'team.memberAdded' => 'メンバーを追加しました',
      'team.invalidAddress' => 'メールアドレスの形式を確認してください',
      'team.alreadyMember' => 'このユーザーはすでにメンバーです',
      'team.backToMembers' => 'メンバー一覧に戻る',
      'team.unregisteredEmail' => 'このアドレスは未登録です',
      'team.registrationHint' => '相手にGenuineCIへの登録を依頼し、登録後にもう一度招待してください。',
      'team.unverifiedEmail' => 'メール認証が完了していません',
      'team.verificationHint' => '相手にメール認証を依頼し、認証後にもう一度招待してください。',
      'team.memberLoadFailed' => 'メンバーを読み込めませんでした。',
      'team.inviteEmail' => 'メールアドレス',
      'team.enterEmail' => 'メールアドレスを入力してください',
      'team.addedSuccess' => 'メンバーをチームに追加しました',
      'team.removeMember' => 'メンバーを削除',
      'team.removeMemberConfirm' =>
        ({required Object name, required Object teamName}) =>
            '「${name}」を「${teamName}」から削除しますか？',
      'team.removedSuccess' => 'メンバーをチームから削除しました',
      'team.accessDenied' => 'チームにアクセスできません。ログインと接続先を確認してください。',
      'team.memberAlreadyAdded' => 'このユーザーはすでにチームのメンバーです。',
      'team.memberNotRegistered' => '追加するユーザーは先にDashboardへ登録してください。',
      'team.memberEmailNotVerified' =>
        '追加するユーザーのメールアドレスが未確認です。本人にDashboardの「設定」→「アカウント」でメール確認を済ませてもらい、もう一度追加してください。',
      'team.memberUnavailable' => 'このアカウントは利用できません。',
      'team.enterValidEmail' => '有効なメールアドレスを入力してください。',
      'team.operationFailed' => 'チームの操作に失敗しました。もう一度お試しください。',
      'team.members' => 'メンバー',
      'team.membersCount' =>
        ({required num count}) =>
            (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('ja'))(
              count,
              other: '${count}人のメンバー',
            ),
      'team.you' => 'あなた',
      'team.noEmail' => 'メールなし',
      'team.deleteTeam' => 'チーム削除',
      'team.deleteSelectedTeam' => 'チームを削除',
      'team.deleteTeamTitle' => 'チームを削除しますか？',
      'team.deleteTeamWarning' =>
        ({required Object teamName}) =>
            '「${teamName}」を削除すると、メンバー全員がこのチームにアクセスできなくなります。この操作は取り消せません。',
      'team.confirmDeletion' => '削除する',
      'team.teamDeleted' => 'チームを削除しました',
      'team.lastTeamTitle' => '最後のチームです',
      'team.deleteTeamConfirm' =>
        ({required Object teamName}) =>
            '本当に「${teamName}」を削除しますか？この操作は元に戻せません。このチームに関連するすべてのワークフロー、シークレット、環境変数が完全に削除されます。',
      'team.deletedSuccess' => 'チームが削除されました',
      'team.cannotDeleteLastTeam' => '最後のチームは削除できません。先に別のチームを作成してください。',
      'logs.builds' => 'ビルド',
      'logs.emptyBuilds' => 'ビルドはまだありません',
      'logs.queued' => '待機中',
      'logs.running' => '実行中',
      'logs.succeeded' => '成功',
      'logs.failed' => '失敗',
      'logs.cancelled' => 'キャンセル済み',
      'logs.skipped' => 'スキップ',
      'logs.timedOut' => 'タイムアウト',
      'logs.cancelBuild' => 'ビルドをキャンセル',
      'logs.cancelling' => 'キャンセル中…',
      'logs.step' => ({required Object number}) => 'ステップ ${number}',
      'logs.exitCode' => ({required Object code}) => '終了コード ${code}',
      'logs.older' => '前のログ',
      'logs.newer' => '次のログ',
      'logs.latest' => '最新のログ',
      'logs.title' => 'CI/CDログ',
      'logs.empty' => 'アクティブなCI/CDログはありません',
      'logs.loadFailed' =>
        ({required Object error}) => 'ログの取得中にエラーが発生しました: ${error}',
      'logs.jobNotFound' => 'ビルドジョブが見つかりません',
      'logs.detailTitle' => '実行ログ',
      'logs.openPreview' => 'プレビューを開く',
      'logs.previewExpiresAt' => ({required Object date}) => '有効期限 ${date}',
      'logs.copyAll' => '全体のログをコピー',
      'logs.nothingToCopy' => 'コピーするログがありません',
      'logs.copiedAll' => '全体のログをクリップボードにコピーしました',
      'logs.copyFailed' =>
        ({required Object error}) => 'ログのコピーに失敗しました: ${error}',
      'logs.noSteps' => 'ログステップがありません',
      'logs.failureReason' => 'ビルドの失敗理由',
      'logs.unavailable' => 'ログがありません。保存期間を過ぎたログと移行前のログは表示されません。',
      'logs.copy' => 'ログをコピー',
      'logs.copied' => 'ログをクリップボードにコピーしました',
      'logs.durationMinutesSeconds' =>
        ({required Object minutes, required Object seconds}) =>
            '${minutes}分${seconds}秒',
      'logs.durationSeconds' => ({required Object seconds}) => '${seconds}秒',
      'logs.retryJob' => '再実行',
      'logs.retrySubmitting' => '送信中…',
      'logs.retryRequested' => '受付済み',
      'logs.retryQueued' => '再実行を受け付けました。',
      'logs.retryFailed' => '再実行の受付を確認できませんでした。最新の状態を確認してから、もう一度お試しください。',
      'logs.retryWaiting' => '再実行の開始を待っています。開始するとログが自動で表示されます。',
      'logs.retryWaitingPreviousLogs' =>
        '再実行の開始を待っています。前回のログを表示中です。新しい実行が始まると自動で切り替わります。',
      'logs.history' => '実行履歴',
      'logs.recent' => '最近の実行',
      'logs.earlier' => 'これまでの実行',
      'logs.usage' => '利用状況',
      'logs.live' => 'ライブ',
      'logs.expand' => '全画面で表示',
      'logs.expandAll' => 'すべて展開',
      'logs.collapseAll' => 'すべて閉じる',
      'logs.stepCount' => ({required Object count}) => '${count}ステップ',
      'logs.search' => '表示中のログを検索',
      'logs.noMatches' => '一致するログがありません',
      'billing.title' => '利用状況と料金',
      'billing.signInRequired' => 'Cloudにサインインすると、このページを利用できます。',
      'billing.teamLoadFailed' => 'チームを読み込めませんでした。',
      'billing.teamAccessDenied' => 'このチームにアクセスできません。ダッシュボードでチームを確認してください。',
      'billing.disabled' => '現在、この接続先では課金機能を利用できません。',
      'billing.returnedFromStripe' =>
        'Stripeから戻りました。変更の反映には時間がかかることがあります。反映されない場合は「再読み込み」を押してください。',
      'billing.ciAvailable' => 'CIを利用できます',
      'billing.monthlyPostpaid' => 'CIの月次後払い',
      'billing.monthlyExplanation' =>
        '1分あたりの税込料金はmacOSが1円、試験提供中のLinuxが0.1円です。月の合計料金の1円未満を切り捨て、翌月に登録カードで自動決済します。',
      'billing.continueCardSetup' => 'カード登録を続ける',
      'billing.setupCard' => '支払い方法を登録',
      'billing.cardRegistered' => '後払い用のカードは登録済みです。',
      'billing.setCardInPortal' => '「支払い方法・請求履歴を開く」から請求用のカードを設定してください。',
      'billing.openPortal' => '支払い方法・請求履歴を開く',
      'billing.monthlyUsage' =>
        ({required Object month}) => '今月の利用状況（${month}）',
      'billing.minutes' => ({required Object minutes}) => '利用時間 ${minutes}分',
      'billing.estimatedAmount' =>
        ({required Object amount}) => '税込見込額 ${amount}円',
      'billing.nextInvoiceDate' =>
        ({required Object date}) => '次回請求予定日 ${date}（日本時間）',
      'billing.usdExplanation' => 'USDでの請求額は、月締め時に円建ての利用料を換算して確定します。',
      'billing.usageUnavailable' => '今月の利用額を取得できませんでした。「再読み込み」で再度確認できます。',
      'billing.openingStripe' => 'Stripeを開く準備をしています…',
      'billing.consentTitle' => '月次後払いに同意しますか？',
      'billing.consentMessage' =>
        ({required Object teamName}) =>
            'チーム「${teamName}」のCIの通常料金は1分1円（税込）です。試験提供中のLinuxには1分0.1円（税込）の割引料金を適用します。利用料は翌月に登録カードから自動決済します。カード登録時の利用料は0円です。',
      'billing.agreeAndContinue' => '同意してStripeへ',
      'billing.paymentRequired' => 'CIを開始するには、このチームの請求用カードを登録してください。',
      'billing.paymentPending' => 'カード登録の完了を待っています。',
      'billing.ciUnavailable' => '現在、CIを開始できません。時間をおいて再読み込みしてください。',
      'billing.authenticationRequired' => 'もう一度サインインしてください。',
      'billing.forbidden' => 'このチームの課金情報にアクセスできません。',
      'billing.cardConsentRequired' => '最新の料金条件を読み込み直して、もう一度同意してください。',
      'billing.contextChanged' => '接続先またはアカウントが変わりました。画面を開き直してください。',
      'billing.subscriptionExists' =>
        'このチームには有効な Stripe の定期契約があります。チームを削除する前に契約を終了してください。',
      'billing.checkoutPending' => '決済を確認しています。時間をおいて再読み込みしてください。',
      'billing.customerMissing' => '管理できる請求アカウントがありません。再読み込みしてください。',
      'billing.launchFailed' => 'Stripeを開けませんでした。もう一度お試しください。',
      'billing.operationFailed' => '課金処理を完了できませんでした。時間をおいてもう一度お試しください。',
      'billing.hint' => '利用料・支払い方法',
      'billing.estimateLabel' => '税込見込額',
      'billing.estimateValue' => ({required Object amount}) => '${amount}円',
      'billing.breakdown' => '料金の内訳',
      'billing.timeLabel' => '課金対象の利用時間',
      'billing.timeValue' => ({required Object minutes}) => '${minutes}分',
      'language.label' => '言語 / Language',
      'language.system' => '端末の設定に合わせる',
      'language.saveFailed' => '言語設定を保存できませんでした。もう一度お試しください。',
      'flowEditor.create' => 'フローを作成',
      'flowEditor.drafts' => 'チームの下書き',
      'flowEditor.selectRepo' => 'リポジトリを選択',
      'flowEditor.draftLoadFailed' => '下書きを取得できませんでした。',
      'flowEditor.recent' => '最近実行したフロー',
      'flowEditor.name' => 'フロー名',
      'flowEditor.path' => 'ファイルの保存先',
      'flowEditor.pathHint' =>
        '既存のフォルダに合わせてください。genuineci/ を作ると openci/ のフローは読み込まれなくなります。',
      'flowEditor.pathError' =>
        'genuineci/ または openci/ 配下の有効な .dart ファイル名を指定してください。',
      'flowEditor.branch' => '対象ブランチ',
      'flowEditor.branchError' => '英数字と . _ / - で有効なブランチ名を入力してください。',
      'flowEditor.nameError' => '1〜64文字の名前を入力してください。',
      'flowEditor.details' => 'フローの設定',
      'flowEditor.save' => '下書きを保存',
      'flowEditor.saved' => '保存済み',
      'flowEditor.conflict' =>
        '同じパスの下書きが既にあるか、他のメンバーが変更しました。コードをコピーしてから一覧を再読み込みしてください。',
      'flowEditor.deleteDraft' => '下書きを削除',
      'flowEditor.deleteHint' => 'チームの下書きを削除します。GitHubのファイルはそのまま残ります。',
      'flowEditor.discardTitle' => '変更を破棄しますか？',
      'flowEditor.discardHint' => '保存していない変更は失われます。',
      'flowEditor.discard' => '破棄',
      'flowEditor.diagram' => 'フロー',
      'flowEditor.code' => 'コード',
      'flowEditor.copy' => 'コードをコピー',
      'flowEditor.copied' => 'コードをコピーしました。',
      'flowEditor.publishHint' =>
        'リポジトリのルートで flutter pub add --dev openci_workflow を実行し、上のファイルと依存関係をPRに含めます。マージ前に実行権限とブランチを確認してください。',
      'flowEditor.openRepo' => 'GitHubで開く',
      'flowEditor.draftHint' => '下書きはチームで共有されます。GitHubへの反映手順は「コード」で確認できます。',
      'flowEditor.push' => 'プッシュ時',
      'flowEditor.pr' => 'プルリクエスト時',
      'flowEditor.noSteps' => '実行しない',
      'flowEditor.emptySteps' => 'ステップを追加すると、このイベントで実行されます。',
      'flowEditor.addStep' => 'ステップを追加',
      'flowEditor.remove' => 'ステップを削除',
      'flowEditor.up' => '上へ移動',
      'flowEditor.down' => '下へ移動',
      'flowEditor.lastStep' => 'フローには1つ以上のステップが必要です。',
      'flowEditor.mac' => 'iOSを含むため、このフローはすべてmacOSで実行されます。',
      'flowEditor.format' => 'フォーマットの確認',
      'flowEditor.analyze' => '静的解析',
      'flowEditor.test' => '単体テスト',
      'flowEditor.apk' => 'Android ビルド（APK）',
      'flowEditor.web' => 'Web ビルド',
      'flowEditor.ios' => 'iOS ビルド（署名なし）',
      'flowEditor.ai' => 'AIで編集',
      'flowEditor.update' => 'フローを更新',
      'flowEditor.request' => '変更したいこと',
      'flowEditor.example' => 'PRに静的解析と単体テストを追加',
      'flowEditor.webExample' => 'プッシュ時にWebビルドを追加',
      'flowEditor.current' => '現在の設定',
      'flowEditor.share' =>
        '変更の依頼文、対象ブランチ、イベントごとのステップをGoogle Geminiに送ります。認証情報やソースコードを入力しないでください。',
      'flowEditor.ask' => '送信して変更案を確認',
      'flowEditor.manual' => '手動で編集',
      'flowEditor.thinking' => '変更案を作成中…',
      'flowEditor.review' => '変更点を確認',
      'flowEditor.apply' => '下書きに適用',
      'flowEditor.tryAgain' => '依頼内容を変更',
      'flowEditor.unchanged' => '変更しないもの',
      'flowEditor.aiError' => '変更案を取得できませんでした。再試行するか手動で編集してください。',
      'flowEditor.unavailable' => 'AI編集は未設定です。管理者に設定を依頼するか、手動で編集してください。',
      'flowEditor.quota' => '本日のAI利用上限に達しました。手動で編集できます。',
      'flowEditor.unsupported' => 'この依頼には対応できません。対象ブランチやステップの変更を指定してください。',
      'flowEditor.noChanges' => '現在の設定と同じです。依頼内容を変更してください。',
      'flowEditor.applyHint' => '適用後も確認してから保存できます。GitHubのファイルは変更されません。',
      _ => null,
    };
  }
}
