// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'credential_config.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$AuthProfile {

@JsonKey(name: 'server_url') String get serverUrl; String get token;@JsonKey(name: 'team_id') String get teamId;@JsonKey(name: 'auth_type') String get authType;@JsonKey(name: 'refresh_token') String get refreshToken;@JsonKey(name: 'supabase_publishable_key', includeIfNull: false) String? get supabasePublishableKey;@JsonKey(name: 'firebase_api_key') String get firebaseApiKey;@JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false) String? get firebaseAuthEmulatorHost;@JsonKey(name: 'firebase_project_id') String get firebaseProjectId;@JsonKey(name: 'functions_region') String get functionsRegion;@JsonKey(name: 'functions_emulator_host', includeIfNull: false) String? get functionsEmulatorHost;@JsonKey(name: 'expires_at') DateTime? get expiresAt;
/// Create a copy of AuthProfile
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AuthProfileCopyWith<AuthProfile> get copyWith => _$AuthProfileCopyWithImpl<AuthProfile>(this as AuthProfile, _$identity);

  /// Serializes this AuthProfile to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as AuthProfile;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AuthProfile&&(identical(other.serverUrl, _this.serverUrl) || other.serverUrl == _this.serverUrl)&&(identical(other.token, _this.token) || other.token == _this.token)&&(identical(other.teamId, _this.teamId) || other.teamId == _this.teamId)&&(identical(other.authType, _this.authType) || other.authType == _this.authType)&&(identical(other.refreshToken, _this.refreshToken) || other.refreshToken == _this.refreshToken)&&(identical(other.supabasePublishableKey, _this.supabasePublishableKey) || other.supabasePublishableKey == _this.supabasePublishableKey)&&(identical(other.firebaseApiKey, _this.firebaseApiKey) || other.firebaseApiKey == _this.firebaseApiKey)&&(identical(other.firebaseAuthEmulatorHost, _this.firebaseAuthEmulatorHost) || other.firebaseAuthEmulatorHost == _this.firebaseAuthEmulatorHost)&&(identical(other.firebaseProjectId, _this.firebaseProjectId) || other.firebaseProjectId == _this.firebaseProjectId)&&(identical(other.functionsRegion, _this.functionsRegion) || other.functionsRegion == _this.functionsRegion)&&(identical(other.functionsEmulatorHost, _this.functionsEmulatorHost) || other.functionsEmulatorHost == _this.functionsEmulatorHost)&&(identical(other.expiresAt, _this.expiresAt) || other.expiresAt == _this.expiresAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as AuthProfile;
  return Object.hash(runtimeType,_this.serverUrl,_this.token,_this.teamId,_this.authType,_this.refreshToken,_this.supabasePublishableKey,_this.firebaseApiKey,_this.firebaseAuthEmulatorHost,_this.firebaseProjectId,_this.functionsRegion,_this.functionsEmulatorHost,_this.expiresAt);
}



}

/// @nodoc
abstract mixin class $AuthProfileCopyWith<$Res>  {
  factory $AuthProfileCopyWith(AuthProfile value, $Res Function(AuthProfile) _then) = _$AuthProfileCopyWithImpl;
@useResult
$Res call({
@JsonKey(name: 'server_url') String serverUrl, String token,@JsonKey(name: 'team_id') String teamId,@JsonKey(name: 'auth_type') String authType,@JsonKey(name: 'refresh_token') String refreshToken,@JsonKey(name: 'supabase_publishable_key', includeIfNull: false) String? supabasePublishableKey,@JsonKey(name: 'firebase_api_key') String firebaseApiKey,@JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false) String? firebaseAuthEmulatorHost,@JsonKey(name: 'firebase_project_id') String firebaseProjectId,@JsonKey(name: 'functions_region') String functionsRegion,@JsonKey(name: 'functions_emulator_host', includeIfNull: false) String? functionsEmulatorHost,@JsonKey(name: 'expires_at') DateTime? expiresAt
});




}
/// @nodoc
class _$AuthProfileCopyWithImpl<$Res>
    implements $AuthProfileCopyWith<$Res> {
  _$AuthProfileCopyWithImpl(this._self, this._then);

  final AuthProfile _self;
  final $Res Function(AuthProfile) _then;

/// Create a copy of AuthProfile
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? serverUrl = null,Object? token = null,Object? teamId = null,Object? authType = null,Object? refreshToken = null,Object? supabasePublishableKey = freezed,Object? firebaseApiKey = null,Object? firebaseAuthEmulatorHost = freezed,Object? firebaseProjectId = null,Object? functionsRegion = null,Object? functionsEmulatorHost = freezed,Object? expiresAt = freezed,}) {
  return _then(AuthProfile(
serverUrl: null == serverUrl ? _self.serverUrl : serverUrl // ignore: cast_nullable_to_non_nullable
as String,token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as String,teamId: null == teamId ? _self.teamId : teamId // ignore: cast_nullable_to_non_nullable
as String,authType: null == authType ? _self.authType : authType // ignore: cast_nullable_to_non_nullable
as String,refreshToken: null == refreshToken ? _self.refreshToken : refreshToken // ignore: cast_nullable_to_non_nullable
as String,supabasePublishableKey: freezed == supabasePublishableKey ? _self.supabasePublishableKey : supabasePublishableKey // ignore: cast_nullable_to_non_nullable
as String?,firebaseApiKey: null == firebaseApiKey ? _self.firebaseApiKey : firebaseApiKey // ignore: cast_nullable_to_non_nullable
as String,firebaseAuthEmulatorHost: freezed == firebaseAuthEmulatorHost ? _self.firebaseAuthEmulatorHost : firebaseAuthEmulatorHost // ignore: cast_nullable_to_non_nullable
as String?,firebaseProjectId: null == firebaseProjectId ? _self.firebaseProjectId : firebaseProjectId // ignore: cast_nullable_to_non_nullable
as String,functionsRegion: null == functionsRegion ? _self.functionsRegion : functionsRegion // ignore: cast_nullable_to_non_nullable
as String,functionsEmulatorHost: freezed == functionsEmulatorHost ? _self.functionsEmulatorHost : functionsEmulatorHost // ignore: cast_nullable_to_non_nullable
as String?,expiresAt: freezed == expiresAt ? _self.expiresAt : expiresAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}

}


/// Adds pattern-matching-related methods to [AuthProfile].
extension AuthProfilePatterns on AuthProfile {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _AuthProfile value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _AuthProfile() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _AuthProfile value)  $default,){
final _that = this;
switch (_that) {
case _AuthProfile():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _AuthProfile value)?  $default,){
final _that = this;
switch (_that) {
case _AuthProfile() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function(@JsonKey(name: 'server_url')  String serverUrl,  String token, @JsonKey(name: 'team_id')  String teamId, @JsonKey(name: 'auth_type')  String authType, @JsonKey(name: 'refresh_token')  String refreshToken, @JsonKey(name: 'supabase_publishable_key', includeIfNull: false)  String? supabasePublishableKey, @JsonKey(name: 'firebase_api_key')  String firebaseApiKey, @JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false)  String? firebaseAuthEmulatorHost, @JsonKey(name: 'firebase_project_id')  String firebaseProjectId, @JsonKey(name: 'functions_region')  String functionsRegion, @JsonKey(name: 'functions_emulator_host', includeIfNull: false)  String? functionsEmulatorHost, @JsonKey(name: 'expires_at')  DateTime? expiresAt)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _AuthProfile() when $default != null:
return $default(_that.serverUrl,_that.token,_that.teamId,_that.authType,_that.refreshToken,_that.supabasePublishableKey,_that.firebaseApiKey,_that.firebaseAuthEmulatorHost,_that.firebaseProjectId,_that.functionsRegion,_that.functionsEmulatorHost,_that.expiresAt);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function(@JsonKey(name: 'server_url')  String serverUrl,  String token, @JsonKey(name: 'team_id')  String teamId, @JsonKey(name: 'auth_type')  String authType, @JsonKey(name: 'refresh_token')  String refreshToken, @JsonKey(name: 'supabase_publishable_key', includeIfNull: false)  String? supabasePublishableKey, @JsonKey(name: 'firebase_api_key')  String firebaseApiKey, @JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false)  String? firebaseAuthEmulatorHost, @JsonKey(name: 'firebase_project_id')  String firebaseProjectId, @JsonKey(name: 'functions_region')  String functionsRegion, @JsonKey(name: 'functions_emulator_host', includeIfNull: false)  String? functionsEmulatorHost, @JsonKey(name: 'expires_at')  DateTime? expiresAt)  $default,) {final _that = this;
switch (_that) {
case _AuthProfile():
return $default(_that.serverUrl,_that.token,_that.teamId,_that.authType,_that.refreshToken,_that.supabasePublishableKey,_that.firebaseApiKey,_that.firebaseAuthEmulatorHost,_that.firebaseProjectId,_that.functionsRegion,_that.functionsEmulatorHost,_that.expiresAt);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function(@JsonKey(name: 'server_url')  String serverUrl,  String token, @JsonKey(name: 'team_id')  String teamId, @JsonKey(name: 'auth_type')  String authType, @JsonKey(name: 'refresh_token')  String refreshToken, @JsonKey(name: 'supabase_publishable_key', includeIfNull: false)  String? supabasePublishableKey, @JsonKey(name: 'firebase_api_key')  String firebaseApiKey, @JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false)  String? firebaseAuthEmulatorHost, @JsonKey(name: 'firebase_project_id')  String firebaseProjectId, @JsonKey(name: 'functions_region')  String functionsRegion, @JsonKey(name: 'functions_emulator_host', includeIfNull: false)  String? functionsEmulatorHost, @JsonKey(name: 'expires_at')  DateTime? expiresAt)?  $default,) {final _that = this;
switch (_that) {
case _AuthProfile() when $default != null:
return $default(_that.serverUrl,_that.token,_that.teamId,_that.authType,_that.refreshToken,_that.supabasePublishableKey,_that.firebaseApiKey,_that.firebaseAuthEmulatorHost,_that.firebaseProjectId,_that.functionsRegion,_that.functionsEmulatorHost,_that.expiresAt);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _AuthProfile extends AuthProfile {
  const _AuthProfile({@JsonKey(name: 'server_url') this.serverUrl = 'http://localhost:8080', this.token = '', @JsonKey(name: 'team_id') this.teamId = '', @JsonKey(name: 'auth_type') this.authType = 'api_key', @JsonKey(name: 'refresh_token') this.refreshToken = '', @JsonKey(name: 'supabase_publishable_key', includeIfNull: false) this.supabasePublishableKey, @JsonKey(name: 'firebase_api_key') this.firebaseApiKey = '', @JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false) this.firebaseAuthEmulatorHost, @JsonKey(name: 'firebase_project_id') this.firebaseProjectId = '', @JsonKey(name: 'functions_region') this.functionsRegion = 'asia-northeast1', @JsonKey(name: 'functions_emulator_host', includeIfNull: false) this.functionsEmulatorHost, @JsonKey(name: 'expires_at') this.expiresAt}): super._();
  factory _AuthProfile.fromJson(Map<String, dynamic> json) => _$AuthProfileFromJson(json);

@override@JsonKey(name: 'server_url') final  String serverUrl;
@override@JsonKey() final  String token;
@override@JsonKey(name: 'team_id') final  String teamId;
@override@JsonKey(name: 'auth_type') final  String authType;
@override@JsonKey(name: 'refresh_token') final  String refreshToken;
@override@JsonKey(name: 'supabase_publishable_key', includeIfNull: false) final  String? supabasePublishableKey;
@override@JsonKey(name: 'firebase_api_key') final  String firebaseApiKey;
@override@JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false) final  String? firebaseAuthEmulatorHost;
@override@JsonKey(name: 'firebase_project_id') final  String firebaseProjectId;
@override@JsonKey(name: 'functions_region') final  String functionsRegion;
@override@JsonKey(name: 'functions_emulator_host', includeIfNull: false) final  String? functionsEmulatorHost;
@override@JsonKey(name: 'expires_at') final  DateTime? expiresAt;

/// Create a copy of AuthProfile
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$AuthProfileCopyWith<_AuthProfile> get copyWith => __$AuthProfileCopyWithImpl<_AuthProfile>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$AuthProfileToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _AuthProfile&&(identical(other.serverUrl, serverUrl) || other.serverUrl == serverUrl)&&(identical(other.token, token) || other.token == token)&&(identical(other.teamId, teamId) || other.teamId == teamId)&&(identical(other.authType, authType) || other.authType == authType)&&(identical(other.refreshToken, refreshToken) || other.refreshToken == refreshToken)&&(identical(other.supabasePublishableKey, supabasePublishableKey) || other.supabasePublishableKey == supabasePublishableKey)&&(identical(other.firebaseApiKey, firebaseApiKey) || other.firebaseApiKey == firebaseApiKey)&&(identical(other.firebaseAuthEmulatorHost, firebaseAuthEmulatorHost) || other.firebaseAuthEmulatorHost == firebaseAuthEmulatorHost)&&(identical(other.firebaseProjectId, firebaseProjectId) || other.firebaseProjectId == firebaseProjectId)&&(identical(other.functionsRegion, functionsRegion) || other.functionsRegion == functionsRegion)&&(identical(other.functionsEmulatorHost, functionsEmulatorHost) || other.functionsEmulatorHost == functionsEmulatorHost)&&(identical(other.expiresAt, expiresAt) || other.expiresAt == expiresAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,serverUrl,token,teamId,authType,refreshToken,supabasePublishableKey,firebaseApiKey,firebaseAuthEmulatorHost,firebaseProjectId,functionsRegion,functionsEmulatorHost,expiresAt);
}



}

/// @nodoc
abstract mixin class _$AuthProfileCopyWith<$Res> implements $AuthProfileCopyWith<$Res> {
  factory _$AuthProfileCopyWith(_AuthProfile value, $Res Function(_AuthProfile) _then) = __$AuthProfileCopyWithImpl;
@override @useResult
$Res call({
@JsonKey(name: 'server_url') String serverUrl, String token,@JsonKey(name: 'team_id') String teamId,@JsonKey(name: 'auth_type') String authType,@JsonKey(name: 'refresh_token') String refreshToken,@JsonKey(name: 'supabase_publishable_key', includeIfNull: false) String? supabasePublishableKey,@JsonKey(name: 'firebase_api_key') String firebaseApiKey,@JsonKey(name: 'firebase_auth_emulator_host', includeIfNull: false) String? firebaseAuthEmulatorHost,@JsonKey(name: 'firebase_project_id') String firebaseProjectId,@JsonKey(name: 'functions_region') String functionsRegion,@JsonKey(name: 'functions_emulator_host', includeIfNull: false) String? functionsEmulatorHost,@JsonKey(name: 'expires_at') DateTime? expiresAt
});




}
/// @nodoc
class __$AuthProfileCopyWithImpl<$Res>
    implements _$AuthProfileCopyWith<$Res> {
  __$AuthProfileCopyWithImpl(this._self, this._then);

  final _AuthProfile _self;
  final $Res Function(_AuthProfile) _then;

/// Create a copy of AuthProfile
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? serverUrl = null,Object? token = null,Object? teamId = null,Object? authType = null,Object? refreshToken = null,Object? supabasePublishableKey = freezed,Object? firebaseApiKey = null,Object? firebaseAuthEmulatorHost = freezed,Object? firebaseProjectId = null,Object? functionsRegion = null,Object? functionsEmulatorHost = freezed,Object? expiresAt = freezed,}) {
  return _then(_AuthProfile(
serverUrl: null == serverUrl ? _self.serverUrl : serverUrl // ignore: cast_nullable_to_non_nullable
as String,token: null == token ? _self.token : token // ignore: cast_nullable_to_non_nullable
as String,teamId: null == teamId ? _self.teamId : teamId // ignore: cast_nullable_to_non_nullable
as String,authType: null == authType ? _self.authType : authType // ignore: cast_nullable_to_non_nullable
as String,refreshToken: null == refreshToken ? _self.refreshToken : refreshToken // ignore: cast_nullable_to_non_nullable
as String,supabasePublishableKey: freezed == supabasePublishableKey ? _self.supabasePublishableKey : supabasePublishableKey // ignore: cast_nullable_to_non_nullable
as String?,firebaseApiKey: null == firebaseApiKey ? _self.firebaseApiKey : firebaseApiKey // ignore: cast_nullable_to_non_nullable
as String,firebaseAuthEmulatorHost: freezed == firebaseAuthEmulatorHost ? _self.firebaseAuthEmulatorHost : firebaseAuthEmulatorHost // ignore: cast_nullable_to_non_nullable
as String?,firebaseProjectId: null == firebaseProjectId ? _self.firebaseProjectId : firebaseProjectId // ignore: cast_nullable_to_non_nullable
as String,functionsRegion: null == functionsRegion ? _self.functionsRegion : functionsRegion // ignore: cast_nullable_to_non_nullable
as String,functionsEmulatorHost: freezed == functionsEmulatorHost ? _self.functionsEmulatorHost : functionsEmulatorHost // ignore: cast_nullable_to_non_nullable
as String?,expiresAt: freezed == expiresAt ? _self.expiresAt : expiresAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}


}


/// @nodoc
mixin _$CredentialConfig {

@JsonKey(name: 'active_profile') String get activeProfile; Map<String, AuthProfile> get profiles;
/// Create a copy of CredentialConfig
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CredentialConfigCopyWith<CredentialConfig> get copyWith => _$CredentialConfigCopyWithImpl<CredentialConfig>(this as CredentialConfig, _$identity);

  /// Serializes this CredentialConfig to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as CredentialConfig;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CredentialConfig&&(identical(other.activeProfile, _this.activeProfile) || other.activeProfile == _this.activeProfile)&&const DeepCollectionEquality().equals(other.profiles, _this.profiles));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as CredentialConfig;
  return Object.hash(runtimeType,_this.activeProfile,const DeepCollectionEquality().hash(_this.profiles));
}

@override
String toString() {
  final _this = this as CredentialConfig;
  return 'CredentialConfig(activeProfile: ${_this.activeProfile}, profiles: ${_this.profiles})';
}


}

/// @nodoc
abstract mixin class $CredentialConfigCopyWith<$Res>  {
  factory $CredentialConfigCopyWith(CredentialConfig value, $Res Function(CredentialConfig) _then) = _$CredentialConfigCopyWithImpl;
@useResult
$Res call({
@JsonKey(name: 'active_profile') String activeProfile, Map<String, AuthProfile> profiles
});




}
/// @nodoc
class _$CredentialConfigCopyWithImpl<$Res>
    implements $CredentialConfigCopyWith<$Res> {
  _$CredentialConfigCopyWithImpl(this._self, this._then);

  final CredentialConfig _self;
  final $Res Function(CredentialConfig) _then;

/// Create a copy of CredentialConfig
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? activeProfile = null,Object? profiles = null,}) {
  return _then(CredentialConfig(
activeProfile: null == activeProfile ? _self.activeProfile : activeProfile // ignore: cast_nullable_to_non_nullable
as String,profiles: null == profiles ? _self.profiles : profiles // ignore: cast_nullable_to_non_nullable
as Map<String, AuthProfile>,
  ));
}

}


/// Adds pattern-matching-related methods to [CredentialConfig].
extension CredentialConfigPatterns on CredentialConfig {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _CredentialConfig value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _CredentialConfig() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _CredentialConfig value)  $default,){
final _that = this;
switch (_that) {
case _CredentialConfig():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _CredentialConfig value)?  $default,){
final _that = this;
switch (_that) {
case _CredentialConfig() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function(@JsonKey(name: 'active_profile')  String activeProfile,  Map<String, AuthProfile> profiles)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _CredentialConfig() when $default != null:
return $default(_that.activeProfile,_that.profiles);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function(@JsonKey(name: 'active_profile')  String activeProfile,  Map<String, AuthProfile> profiles)  $default,) {final _that = this;
switch (_that) {
case _CredentialConfig():
return $default(_that.activeProfile,_that.profiles);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function(@JsonKey(name: 'active_profile')  String activeProfile,  Map<String, AuthProfile> profiles)?  $default,) {final _that = this;
switch (_that) {
case _CredentialConfig() when $default != null:
return $default(_that.activeProfile,_that.profiles);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _CredentialConfig implements CredentialConfig {
  const _CredentialConfig({@JsonKey(name: 'active_profile') this.activeProfile = 'default',  Map<String, AuthProfile> profiles = const {}}): _profiles = profiles;
  factory _CredentialConfig.fromJson(Map<String, dynamic> json) => _$CredentialConfigFromJson(json);

@override@JsonKey(name: 'active_profile') final  String activeProfile;
 final  Map<String, AuthProfile> _profiles;
@override@JsonKey() Map<String, AuthProfile> get profiles {
  if (_profiles is EqualUnmodifiableMapView) return _profiles;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_profiles);
}


/// Create a copy of CredentialConfig
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$CredentialConfigCopyWith<_CredentialConfig> get copyWith => __$CredentialConfigCopyWithImpl<_CredentialConfig>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$CredentialConfigToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _CredentialConfig&&(identical(other.activeProfile, activeProfile) || other.activeProfile == activeProfile)&&const DeepCollectionEquality().equals(other.profiles, _profiles));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,activeProfile,const DeepCollectionEquality().hash(_profiles));
}

@override
String toString() {
    return 'CredentialConfig(activeProfile: $activeProfile, profiles: $profiles)';
}


}

/// @nodoc
abstract mixin class _$CredentialConfigCopyWith<$Res> implements $CredentialConfigCopyWith<$Res> {
  factory _$CredentialConfigCopyWith(_CredentialConfig value, $Res Function(_CredentialConfig) _then) = __$CredentialConfigCopyWithImpl;
@override @useResult
$Res call({
@JsonKey(name: 'active_profile') String activeProfile, Map<String, AuthProfile> profiles
});




}
/// @nodoc
class __$CredentialConfigCopyWithImpl<$Res>
    implements _$CredentialConfigCopyWith<$Res> {
  __$CredentialConfigCopyWithImpl(this._self, this._then);

  final _CredentialConfig _self;
  final $Res Function(_CredentialConfig) _then;

/// Create a copy of CredentialConfig
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? activeProfile = null,Object? profiles = null,}) {
  return _then(_CredentialConfig(
activeProfile: null == activeProfile ? _self.activeProfile : activeProfile // ignore: cast_nullable_to_non_nullable
as String,profiles: null == profiles ? _self._profiles : profiles // ignore: cast_nullable_to_non_nullable
as Map<String, AuthProfile>,
  ));
}


}

// dart format on
