// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'credential_config.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_AuthProfile _$AuthProfileFromJson(Map<String, dynamic> json) => _AuthProfile(
  serverUrl: json['server_url'] as String? ?? 'http://localhost:8080',
  token: json['token'] as String? ?? '',
  teamId: json['team_id'] as String? ?? '',
  authType: json['auth_type'] as String? ?? 'api_key',
  refreshToken: json['refresh_token'] as String? ?? '',
  supabasePublishableKey: json['supabase_publishable_key'] as String?,
  firebaseApiKey: json['firebase_api_key'] as String? ?? '',
  firebaseAuthEmulatorHost: json['firebase_auth_emulator_host'] as String?,
  firebaseProjectId: json['firebase_project_id'] as String? ?? '',
  functionsRegion: json['functions_region'] as String? ?? 'asia-northeast1',
  functionsEmulatorHost: json['functions_emulator_host'] as String?,
  expiresAt: json['expires_at'] == null
      ? null
      : DateTime.parse(json['expires_at'] as String),
);

Map<String, dynamic> _$AuthProfileToJson(_AuthProfile instance) =>
    <String, dynamic>{
      'server_url': instance.serverUrl,
      'token': instance.token,
      'team_id': instance.teamId,
      'auth_type': instance.authType,
      'refresh_token': instance.refreshToken,
      'supabase_publishable_key': ?instance.supabasePublishableKey,
      'firebase_api_key': instance.firebaseApiKey,
      'firebase_auth_emulator_host': ?instance.firebaseAuthEmulatorHost,
      'firebase_project_id': instance.firebaseProjectId,
      'functions_region': instance.functionsRegion,
      'functions_emulator_host': ?instance.functionsEmulatorHost,
      'expires_at': instance.expiresAt?.toIso8601String(),
    };

_CredentialConfig _$CredentialConfigFromJson(Map<String, dynamic> json) =>
    _CredentialConfig(
      activeProfile: json['active_profile'] as String? ?? 'default',
      profiles:
          (json['profiles'] as Map<String, dynamic>?)?.map(
            (k, e) =>
                MapEntry(k, AuthProfile.fromJson(e as Map<String, dynamic>)),
          ) ??
          const {},
    );

Map<String, dynamic> _$CredentialConfigToJson(_CredentialConfig instance) =>
    <String, dynamic>{
      'active_profile': instance.activeProfile,
      'profiles': instance.profiles,
    };
