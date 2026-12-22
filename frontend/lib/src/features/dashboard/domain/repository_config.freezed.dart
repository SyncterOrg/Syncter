// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'repository_config.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$RepositoryConfig {

 String get id; String get name; String get path; String? get rcloneConfig; String get type; String get remoteName; String get defaultCompression; String? get connectionId;@JsonKey(includeFromJson: false, includeToJson: false) ExcludeRules get excludeRules;
/// Create a copy of RepositoryConfig
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$RepositoryConfigCopyWith<RepositoryConfig> get copyWith => _$RepositoryConfigCopyWithImpl<RepositoryConfig>(this as RepositoryConfig, _$identity);

  /// Serializes this RepositoryConfig to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as RepositoryConfig;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is RepositoryConfig&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.name, _this.name) || other.name == _this.name)&&(identical(other.path, _this.path) || other.path == _this.path)&&(identical(other.rcloneConfig, _this.rcloneConfig) || other.rcloneConfig == _this.rcloneConfig)&&(identical(other.type, _this.type) || other.type == _this.type)&&(identical(other.remoteName, _this.remoteName) || other.remoteName == _this.remoteName)&&(identical(other.defaultCompression, _this.defaultCompression) || other.defaultCompression == _this.defaultCompression)&&(identical(other.connectionId, _this.connectionId) || other.connectionId == _this.connectionId)&&(identical(other.excludeRules, _this.excludeRules) || other.excludeRules == _this.excludeRules));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as RepositoryConfig;
  return Object.hash(runtimeType,_this.id,_this.name,_this.path,_this.rcloneConfig,_this.type,_this.remoteName,_this.defaultCompression,_this.connectionId,_this.excludeRules);
}

@override
String toString() {
  final _this = this as RepositoryConfig;
  return 'RepositoryConfig(id: ${_this.id}, name: ${_this.name}, path: ${_this.path}, rcloneConfig: ${_this.rcloneConfig}, type: ${_this.type}, remoteName: ${_this.remoteName}, defaultCompression: ${_this.defaultCompression}, connectionId: ${_this.connectionId}, excludeRules: ${_this.excludeRules})';
}


}

/// @nodoc
abstract mixin class $RepositoryConfigCopyWith<$Res>  {
  factory $RepositoryConfigCopyWith(RepositoryConfig value, $Res Function(RepositoryConfig) _then) = _$RepositoryConfigCopyWithImpl;
@useResult
$Res call({
 String id, String name, String path, String? rcloneConfig, String type, String remoteName, String defaultCompression, String? connectionId,@JsonKey(includeFromJson: false, includeToJson: false) ExcludeRules excludeRules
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
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? name = null,Object? path = null,Object? rcloneConfig = freezed,Object? type = null,Object? remoteName = null,Object? defaultCompression = null,Object? connectionId = freezed,Object? excludeRules = null,}) {
  return _then(RepositoryConfig(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,path: null == path ? _self.path : path // ignore: cast_nullable_to_non_nullable
as String,rcloneConfig: freezed == rcloneConfig ? _self.rcloneConfig : rcloneConfig // ignore: cast_nullable_to_non_nullable
as String?,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as String,remoteName: null == remoteName ? _self.remoteName : remoteName // ignore: cast_nullable_to_non_nullable
as String,defaultCompression: null == defaultCompression ? _self.defaultCompression : defaultCompression // ignore: cast_nullable_to_non_nullable
as String,connectionId: freezed == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String?,excludeRules: null == excludeRules ? _self.excludeRules : excludeRules // ignore: cast_nullable_to_non_nullable
as ExcludeRules,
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String name,  String path,  String? rcloneConfig,  String type,  String remoteName,  String defaultCompression,  String? connectionId, @JsonKey(includeFromJson: false, includeToJson: false)  ExcludeRules excludeRules)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _RepositoryConfig() when $default != null:
return $default(_that.id,_that.name,_that.path,_that.rcloneConfig,_that.type,_that.remoteName,_that.defaultCompression,_that.connectionId,_that.excludeRules);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String name,  String path,  String? rcloneConfig,  String type,  String remoteName,  String defaultCompression,  String? connectionId, @JsonKey(includeFromJson: false, includeToJson: false)  ExcludeRules excludeRules)  $default,) {final _that = this;
switch (_that) {
case _RepositoryConfig():
return $default(_that.id,_that.name,_that.path,_that.rcloneConfig,_that.type,_that.remoteName,_that.defaultCompression,_that.connectionId,_that.excludeRules);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String name,  String path,  String? rcloneConfig,  String type,  String remoteName,  String defaultCompression,  String? connectionId, @JsonKey(includeFromJson: false, includeToJson: false)  ExcludeRules excludeRules)?  $default,) {final _that = this;
switch (_that) {
case _RepositoryConfig() when $default != null:
return $default(_that.id,_that.name,_that.path,_that.rcloneConfig,_that.type,_that.remoteName,_that.defaultCompression,_that.connectionId,_that.excludeRules);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _RepositoryConfig implements RepositoryConfig {
  const _RepositoryConfig({required this.id, required this.name, required this.path, this.rcloneConfig, this.type = 'local', this.remoteName = '', this.defaultCompression = '', this.connectionId, @JsonKey(includeFromJson: false, includeToJson: false) this.excludeRules = const ExcludeRules.empty()});
  factory _RepositoryConfig.fromJson(Map<String, dynamic> json) => _$RepositoryConfigFromJson(json);

@override final  String id;
@override final  String name;
@override final  String path;
@override final  String? rcloneConfig;
@override@JsonKey() final  String type;
@override@JsonKey() final  String remoteName;
@override@JsonKey() final  String defaultCompression;
@override final  String? connectionId;
@override@JsonKey(includeFromJson: false, includeToJson: false) final  ExcludeRules excludeRules;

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
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _RepositoryConfig&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.path, path) || other.path == path)&&(identical(other.rcloneConfig, rcloneConfig) || other.rcloneConfig == rcloneConfig)&&(identical(other.type, type) || other.type == type)&&(identical(other.remoteName, remoteName) || other.remoteName == remoteName)&&(identical(other.defaultCompression, defaultCompression) || other.defaultCompression == defaultCompression)&&(identical(other.connectionId, connectionId) || other.connectionId == connectionId)&&(identical(other.excludeRules, excludeRules) || other.excludeRules == excludeRules));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,name,path,rcloneConfig,type,remoteName,defaultCompression,connectionId,excludeRules);
}

@override
String toString() {
    return 'RepositoryConfig(id: $id, name: $name, path: $path, rcloneConfig: $rcloneConfig, type: $type, remoteName: $remoteName, defaultCompression: $defaultCompression, connectionId: $connectionId, excludeRules: $excludeRules)';
}


}

/// @nodoc
abstract mixin class _$RepositoryConfigCopyWith<$Res> implements $RepositoryConfigCopyWith<$Res> {
  factory _$RepositoryConfigCopyWith(_RepositoryConfig value, $Res Function(_RepositoryConfig) _then) = __$RepositoryConfigCopyWithImpl;
@override @useResult
$Res call({
 String id, String name, String path, String? rcloneConfig, String type, String remoteName, String defaultCompression, String? connectionId,@JsonKey(includeFromJson: false, includeToJson: false) ExcludeRules excludeRules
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
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? path = null,Object? rcloneConfig = freezed,Object? type = null,Object? remoteName = null,Object? defaultCompression = null,Object? connectionId = freezed,Object? excludeRules = null,}) {
  return _then(_RepositoryConfig(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,path: null == path ? _self.path : path // ignore: cast_nullable_to_non_nullable
as String,rcloneConfig: freezed == rcloneConfig ? _self.rcloneConfig : rcloneConfig // ignore: cast_nullable_to_non_nullable
as String?,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as String,remoteName: null == remoteName ? _self.remoteName : remoteName // ignore: cast_nullable_to_non_nullable
as String,defaultCompression: null == defaultCompression ? _self.defaultCompression : defaultCompression // ignore: cast_nullable_to_non_nullable
as String,connectionId: freezed == connectionId ? _self.connectionId : connectionId // ignore: cast_nullable_to_non_nullable
as String?,excludeRules: null == excludeRules ? _self.excludeRules : excludeRules // ignore: cast_nullable_to_non_nullable
as ExcludeRules,
  ));
}


}

// dart format on
