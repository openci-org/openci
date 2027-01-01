import 'package:freezed_annotation/freezed_annotation.dart';

part 'credential_config.freezed.dart';
part 'credential_config.g.dart';

@Freezed(fromJson: true, toJson: true)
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
    // Round-trip settings from older CLI profiles without using them for requests.
    @JsonKey(includeFromJson: false, includeToJson: false)
    @Default({})
    Map<String, dynamic> extraSettings,
    @JsonKey(name: 'expires_at') DateTime? expiresAt,
  }) = _AuthProfile;

  factory AuthProfile.fromJson(Map<String, dynamic> json) {
    final profile = _$AuthProfileFromJson(json);
    if (profile.isSupabase) return profile;
    final known = profile.toJson();
    final extra = Map<String, dynamic>.from(json)
      ..removeWhere((key, _) => known.containsKey(key));
    return profile.copyWith(extraSettings: extra);
  }

  bool get isSupabase => authType == 'supabase';

  @override
  String toString() {
    final maskedToken = token.isEmpty ? '' : '***';
    return 'AuthProfile(serverUrl: $serverUrl, token: $maskedToken, teamId: $teamId, authType: $authType)';
  }
}

@Freezed(fromJson: true, toJson: true)
abstract class CredentialConfig with _$CredentialConfig {
  const factory CredentialConfig({
    @JsonKey(name: 'active_profile') @Default('default') String activeProfile,
    @JsonKey(toJson: _encodeProfiles)
    @Default({})
    Map<String, AuthProfile> profiles,
  }) = _CredentialConfig;

  factory CredentialConfig.fromJson(Map<String, dynamic> json) =>
      _$CredentialConfigFromJson(json);
}

Map<String, dynamic> _encodeProfiles(Map<String, AuthProfile> profiles) =>
    profiles.map(
      (name, profile) =>
          MapEntry(name, {...profile.extraSettings, ...profile.toJson()}),
    );
