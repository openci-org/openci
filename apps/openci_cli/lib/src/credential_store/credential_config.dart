import 'package:freezed_annotation/freezed_annotation.dart';

part 'credential_config.freezed.dart';
part 'credential_config.g.dart';

@freezed
abstract class AuthProfile with _$AuthProfile {
  const AuthProfile._();

  const factory AuthProfile({
    @JsonKey(name: 'server_url')
    @Default('http://localhost:8080')
    String serverUrl,
    @Default('') String token,
    @JsonKey(name: 'team_id') @Default('') String teamId,
    @JsonKey(name: 'auth_type') @Default('api_key') String authType,
    @JsonKey(name: 'refresh_token') @Default('') String refreshToken,
    @JsonKey(name: 'supabase_publishable_key', includeIfNull: false)
    String? supabasePublishableKey,
    @JsonKey(name: 'firebase_api_key') @Default('') String firebaseApiKey,
    @JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false)
    String? firebaseAuthEmulatorHost,
    @JsonKey(name: 'firebase_project_id') @Default('') String firebaseProjectId,
    @JsonKey(name: 'functions_region')
    @Default('asia-northeast1')
    String functionsRegion,
    @JsonKey(name: 'functions_emulator_host', includeIfNull: false)
    String? functionsEmulatorHost,
    @JsonKey(name: 'expires_at') DateTime? expiresAt,
  }) = _AuthProfile;

  factory AuthProfile.fromJson(Map<String, dynamic> json) =>
      _$AuthProfileFromJson(json);

  bool get isSupabase => authType == 'supabase';
  bool get hasUserSession => isSupabase || authType == 'firebase';

  @override
  String toString() {
    final maskedToken = token.isEmpty ? '' : '***';
    return 'AuthProfile(serverUrl: $serverUrl, token: $maskedToken, teamId: $teamId, authType: $authType)';
  }
}

@freezed
abstract class CredentialConfig with _$CredentialConfig {
  const factory CredentialConfig({
    @JsonKey(name: 'active_profile') @Default('default') String activeProfile,
    @Default({}) Map<String, AuthProfile> profiles,
  }) = _CredentialConfig;

  factory CredentialConfig.fromJson(Map<String, dynamic> json) =>
      _$CredentialConfigFromJson(json);
}
