// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'snapshot_group.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$SnapshotGroup {

/// Composite key: "host:path1,path2,..."
 String get groupKey; String get hostname; List<String> get paths;/// Snapshots sorted newest-first.
 List<SnapshotSummary> get versions;
/// Create a copy of SnapshotGroup
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SnapshotGroupCopyWith<SnapshotGroup> get copyWith => _$SnapshotGroupCopyWithImpl<SnapshotGroup>(this as SnapshotGroup, _$identity);

  /// Serializes this SnapshotGroup to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as SnapshotGroup;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SnapshotGroup&&(identical(other.groupKey, _this.groupKey) || other.groupKey == _this.groupKey)&&(identical(other.hostname, _this.hostname) || other.hostname == _this.hostname)&&const DeepCollectionEquality().equals(other.paths, _this.paths)&&const DeepCollectionEquality().equals(other.versions, _this.versions));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as SnapshotGroup;
  return Object.hash(runtimeType,_this.groupKey,_this.hostname,const DeepCollectionEquality().hash(_this.paths),const DeepCollectionEquality().hash(_this.versions));
}

@override
String toString() {
  final _this = this as SnapshotGroup;
  return 'SnapshotGroup(groupKey: ${_this.groupKey}, hostname: ${_this.hostname}, paths: ${_this.paths}, versions: ${_this.versions})';
}


}

/// @nodoc
abstract mixin class $SnapshotGroupCopyWith<$Res>  {
  factory $SnapshotGroupCopyWith(SnapshotGroup value, $Res Function(SnapshotGroup) _then) = _$SnapshotGroupCopyWithImpl;
@useResult
$Res call({
 String groupKey, String hostname, List<String> paths, List<SnapshotSummary> versions
});




}
/// @nodoc
class _$SnapshotGroupCopyWithImpl<$Res>
    implements $SnapshotGroupCopyWith<$Res> {
  _$SnapshotGroupCopyWithImpl(this._self, this._then);

  final SnapshotGroup _self;
  final $Res Function(SnapshotGroup) _then;

/// Create a copy of SnapshotGroup
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? groupKey = null,Object? hostname = null,Object? paths = null,Object? versions = null,}) {
  return _then(SnapshotGroup(
groupKey: null == groupKey ? _self.groupKey : groupKey // ignore: cast_nullable_to_non_nullable
as String,hostname: null == hostname ? _self.hostname : hostname // ignore: cast_nullable_to_non_nullable
as String,paths: null == paths ? _self.paths : paths // ignore: cast_nullable_to_non_nullable
as List<String>,versions: null == versions ? _self.versions : versions // ignore: cast_nullable_to_non_nullable
as List<SnapshotSummary>,
  ));
}

}


/// Adds pattern-matching-related methods to [SnapshotGroup].
extension SnapshotGroupPatterns on SnapshotGroup {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _SnapshotGroup value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _SnapshotGroup() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _SnapshotGroup value)  $default,){
final _that = this;
switch (_that) {
case _SnapshotGroup():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _SnapshotGroup value)?  $default,){
final _that = this;
switch (_that) {
case _SnapshotGroup() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String groupKey,  String hostname,  List<String> paths,  List<SnapshotSummary> versions)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _SnapshotGroup() when $default != null:
return $default(_that.groupKey,_that.hostname,_that.paths,_that.versions);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String groupKey,  String hostname,  List<String> paths,  List<SnapshotSummary> versions)  $default,) {final _that = this;
switch (_that) {
case _SnapshotGroup():
return $default(_that.groupKey,_that.hostname,_that.paths,_that.versions);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String groupKey,  String hostname,  List<String> paths,  List<SnapshotSummary> versions)?  $default,) {final _that = this;
switch (_that) {
case _SnapshotGroup() when $default != null:
return $default(_that.groupKey,_that.hostname,_that.paths,_that.versions);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _SnapshotGroup extends SnapshotGroup {
  const _SnapshotGroup({required this.groupKey, required this.hostname,  List<String> paths = const [],  List<SnapshotSummary> versions = const []}): _paths = paths,_versions = versions,super._();
  factory _SnapshotGroup.fromJson(Map<String, dynamic> json) => _$SnapshotGroupFromJson(json);

/// Composite key: "host:path1,path2,..."
@override final  String groupKey;
@override final  String hostname;
 final  List<String> _paths;
@override@JsonKey() List<String> get paths {
  if (_paths is EqualUnmodifiableListView) return _paths;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_paths);
}

/// Snapshots sorted newest-first.
 final  List<SnapshotSummary> _versions;
/// Snapshots sorted newest-first.
@override@JsonKey() List<SnapshotSummary> get versions {
  if (_versions is EqualUnmodifiableListView) return _versions;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_versions);
}


/// Create a copy of SnapshotGroup
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$SnapshotGroupCopyWith<_SnapshotGroup> get copyWith => __$SnapshotGroupCopyWithImpl<_SnapshotGroup>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$SnapshotGroupToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _SnapshotGroup&&(identical(other.groupKey, groupKey) || other.groupKey == groupKey)&&(identical(other.hostname, hostname) || other.hostname == hostname)&&const DeepCollectionEquality().equals(other.paths, _paths)&&const DeepCollectionEquality().equals(other.versions, _versions));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,groupKey,hostname,const DeepCollectionEquality().hash(_paths),const DeepCollectionEquality().hash(_versions));
}

@override
String toString() {
    return 'SnapshotGroup(groupKey: $groupKey, hostname: $hostname, paths: $paths, versions: $versions)';
}


}

/// @nodoc
abstract mixin class _$SnapshotGroupCopyWith<$Res> implements $SnapshotGroupCopyWith<$Res> {
  factory _$SnapshotGroupCopyWith(_SnapshotGroup value, $Res Function(_SnapshotGroup) _then) = __$SnapshotGroupCopyWithImpl;
@override @useResult
$Res call({
 String groupKey, String hostname, List<String> paths, List<SnapshotSummary> versions
});




}
/// @nodoc
class __$SnapshotGroupCopyWithImpl<$Res>
    implements _$SnapshotGroupCopyWith<$Res> {
  __$SnapshotGroupCopyWithImpl(this._self, this._then);

  final _SnapshotGroup _self;
  final $Res Function(_SnapshotGroup) _then;

/// Create a copy of SnapshotGroup
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? groupKey = null,Object? hostname = null,Object? paths = null,Object? versions = null,}) {
  return _then(_SnapshotGroup(
groupKey: null == groupKey ? _self.groupKey : groupKey // ignore: cast_nullable_to_non_nullable
as String,hostname: null == hostname ? _self.hostname : hostname // ignore: cast_nullable_to_non_nullable
as String,paths: null == paths ? _self._paths : paths // ignore: cast_nullable_to_non_nullable
as List<String>,versions: null == versions ? _self._versions : versions // ignore: cast_nullable_to_non_nullable
as List<SnapshotSummary>,
  ));
}


}

// dart format on
