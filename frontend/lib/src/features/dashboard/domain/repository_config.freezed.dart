// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'repository_config.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$RepositoryConfig {

 String get id; String get name; String get path;// Local path or remote URL
 String get password;// Stored locally for repository access
 String? get rcloneConfig;// Optional rclone config content
 String get type;// 'local', 's3', 'b2'
 String get remoteName;// Actual rclone remote name (empty = local)
 String get defaultCompression;// Empty means inherit global default
 String? get connectionId;
/// Create a copy of RepositoryConfig
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RepositoryConfigCopyWith<RepositoryConfig> get copyWith => _$RepositoryConfigCopyWithImpl<RepositoryConfig>(this as RepositoryConfig, _$identity);

  /// Serializes this RepositoryConfig to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RepositoryConfig&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.path, path) || other.path == path)&&(identical(other.password, password) || other.password == password)&&(identical(other.rcloneConfig, rcloneConfig) || other.rcloneConfig == rcloneConfig)&&(identical(other.type, type) || other.type == type)&&(identical(other.remoteName, remoteName) || other.remoteName == remoteName)&&(identical(other.defaultCompression, defaultCompression) || other.defaultCompression == defaultCompression)&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode => Object.hash(runtimeType,id,name,path,password,rcloneConfig,type,remoteName,defaultCompression,connectionId);

@override
String toString() {
  return 'RepositoryConfig(id: $id, name: $name, path: $path, password: $password, rcloneConfig: $rcloneConfig, type: $type, remoteName: $remoteName, defaultCompression: $defaultCompression, connectionId: $connectionId)';
}


}

/// @nodoc
abstract mixin class $RepositoryConfigCopyWith<$Res>  {
  factory $RepositoryConfigCopyWith(RepositoryConfig value, $Res Function(RepositoryConfig) _then) = _$RepositoryConfigCopyWithImpl;
@useResult
$Res call({
 String id, String name, String path, String password, String? rcloneConfig, String type, String remoteName, String defaultCompression, String? connectionId
});




}
/// @nodoc
class _$RepositoryConfigCopyWithImpl<$Res>
    implements $RepositoryConfigCopyWith<$Res> {
  _$RepositoryConfigCopyWithImpl(this._self, this._then);

  final RepositoryConfig _self;
  final $Res Function(RepositoryConfig) _then;

/// Create a copy of RepositoryConfig
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? name = null,Object? path = null,Object? password = null,Object? rcloneConfig = freezed,Object? type = null,Object? remoteName = null,Object? defaultCompression = null,Object? connectionId = freezed,}) {
  return _then(_self.copyWith(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,path: null == path ? _self.path : path // ignore: cast_nullable_to_non_nullable
as String,password: null == password ? _self.password : password // ignore: cast_nullable_to_non_nullable
as String,rcloneConfig: freezed == rcloneConfig ? _self.rcloneConfig : rcloneConfig // ignore: cast_nullable_to_non_nullable
as String?,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as String,remoteName: null == remoteName ? _self.remoteName : remoteName // ignore: cast_nullable_to_non_nullable
as String,defaultCompression: null == defaultCompression ? _self.defaultCompression : defaultCompression // ignore: cast_nullable_to_non_nullable
as String,connectionId: freezed == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}

}


/// Adds pattern-matching-related methods to [RepositoryConfig].
extension RepositoryConfigPatterns on RepositoryConfig {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _RepositoryConfig value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _RepositoryConfig() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _RepositoryConfig value)  $default,){
final _that = this;
switch (_that) {
case _RepositoryConfig():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _RepositoryConfig value)?  $default,){
final _that = this;
switch (_that) {
case _RepositoryConfig() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String name,  String path,  String password,  String? rcloneConfig,  String type,  String remoteName,  String defaultCompression,  String? connectionId)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _RepositoryConfig() when $default != null:
return $default(_that.id,_that.name,_that.path,_that.password,_that.rcloneConfig,_that.type,_that.remoteName,_that.defaultCompression,_that.connectionId);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String name,  String path,  String password,  String? rcloneConfig,  String type,  String remoteName,  String defaultCompression,  String? connectionId)  $default,) {final _that = this;
switch (_that) {
case _RepositoryConfig():
return $default(_that.id,_that.name,_that.path,_that.password,_that.rcloneConfig,_that.type,_that.remoteName,_that.defaultCompression,_that.connectionId);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String name,  String path,  String password,  String? rcloneConfig,  String type,  String remoteName,  String defaultCompression,  String? connectionId)?  $default,) {final _that = this;
switch (_that) {
case _RepositoryConfig() when $default != null:
return $default(_that.id,_that.name,_that.path,_that.password,_that.rcloneConfig,_that.type,_that.remoteName,_that.defaultCompression,_that.connectionId);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _RepositoryConfig implements RepositoryConfig {
  const _RepositoryConfig({required this.id, required this.name, required this.path, required this.password, this.rcloneConfig, this.type = 'local', this.remoteName = '', this.defaultCompression = '', this.connectionId});
  factory _RepositoryConfig.fromJson(Map<String, dynamic> json) => _$RepositoryConfigFromJson(json);

@override final  String id;
@override final  String name;
@override final  String path;
// Local path or remote URL
@override final  String password;
// Stored locally for repository access
@override final  String? rcloneConfig;
// Optional rclone config content
@override@JsonKey() final  String type;
// 'local', 's3', 'b2'
@override@JsonKey() final  String remoteName;
// Actual rclone remote name (empty = local)
@override@JsonKey() final  String defaultCompression;
// Empty means inherit global default
@override final  String? connectionId;

/// Create a copy of RepositoryConfig
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$RepositoryConfigCopyWith<_RepositoryConfig> get copyWith => __$RepositoryConfigCopyWithImpl<_RepositoryConfig>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$RepositoryConfigToJson(this, );
}

@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is _RepositoryConfig&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.path, path) || other.path == path)&&(identical(other.password, password) || other.password == password)&&(identical(other.rcloneConfig, rcloneConfig) || other.rcloneConfig == rcloneConfig)&&(identical(other.type, type) || other.type == type)&&(identical(other.remoteName, remoteName) || other.remoteName == remoteName)&&(identical(other.defaultCompression, defaultCompression) || other.defaultCompression == defaultCompression)&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode => Object.hash(runtimeType,id,name,path,password,rcloneConfig,type,remoteName,defaultCompression,connectionId);

@override
String toString() {
  return 'RepositoryConfig(id: $id, name: $name, path: $path, password: $password, rcloneConfig: $rcloneConfig, type: $type, remoteName: $remoteName, defaultCompression: $defaultCompression, connectionId: $connectionId)';
}


}

/// @nodoc
abstract mixin class _$RepositoryConfigCopyWith<$Res> implements $RepositoryConfigCopyWith<$Res> {
  factory _$RepositoryConfigCopyWith(_RepositoryConfig value, $Res Function(_RepositoryConfig) _then) = __$RepositoryConfigCopyWithImpl;
@override @useResult
$Res call({
 String id, String name, String path, String password, String? rcloneConfig, String type, String remoteName, String defaultCompression, String? connectionId
});




}
/// @nodoc
class __$RepositoryConfigCopyWithImpl<$Res>
    implements _$RepositoryConfigCopyWith<$Res> {
  __$RepositoryConfigCopyWithImpl(this._self, this._then);

  final _RepositoryConfig _self;
  final $Res Function(_RepositoryConfig) _then;

/// Create a copy of RepositoryConfig
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? path = null,Object? password = null,Object? rcloneConfig = freezed,Object? type = null,Object? remoteName = null,Object? defaultCompression = null,Object? connectionId = freezed,}) {
  return _then(_RepositoryConfig(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,path: null == path ? _self.path : path // ignore: cast_nullable_to_non_nullable
as String,password: null == password ? _self.password : password // ignore: cast_nullable_to_non_nullable
as String,rcloneConfig: freezed == rcloneConfig ? _self.rcloneConfig : rcloneConfig // ignore: cast_nullable_to_non_nullable
as String?,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as String,remoteName: null == remoteName ? _self.remoteName : remoteName // ignore: cast_nullable_to_non_nullable
as String,defaultCompression: null == defaultCompression ? _self.defaultCompression : defaultCompression // ignore: cast_nullable_to_non_nullable
as String,connectionId: freezed == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

// dart format on
