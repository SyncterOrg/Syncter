// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'extract_progress.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$ExtractProgress {

 bool get active; int get filesFinished; int get filesTotal; int get bytesWritten; int get bytesTotal; String get currentPath;
/// Create a copy of ExtractProgress
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ExtractProgressCopyWith<ExtractProgress> get copyWith => _$ExtractProgressCopyWithImpl<ExtractProgress>(this as ExtractProgress, _$identity);

  /// Serializes this ExtractProgress to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as ExtractProgress;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ExtractProgress&&(identical(other.active, _this.active) || other.active == _this.active)&&(identical(other.filesFinished, _this.filesFinished) || other.filesFinished == _this.filesFinished)&&(identical(other.filesTotal, _this.filesTotal) || other.filesTotal == _this.filesTotal)&&(identical(other.bytesWritten, _this.bytesWritten) || other.bytesWritten == _this.bytesWritten)&&(identical(other.bytesTotal, _this.bytesTotal) || other.bytesTotal == _this.bytesTotal)&&(identical(other.currentPath, _this.currentPath) || other.currentPath == _this.currentPath));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as ExtractProgress;
  return Object.hash(runtimeType,_this.active,_this.filesFinished,_this.filesTotal,_this.bytesWritten,_this.bytesTotal,_this.currentPath);
}

@override
String toString() {
  final _this = this as ExtractProgress;
  return 'ExtractProgress(active: ${_this.active}, filesFinished: ${_this.filesFinished}, filesTotal: ${_this.filesTotal}, bytesWritten: ${_this.bytesWritten}, bytesTotal: ${_this.bytesTotal}, currentPath: ${_this.currentPath})';
}


}

/// @nodoc
abstract mixin class $ExtractProgressCopyWith<$Res>  {
  factory $ExtractProgressCopyWith(ExtractProgress value, $Res Function(ExtractProgress) _then) = _$ExtractProgressCopyWithImpl;
@useResult
$Res call({
 bool active, int filesFinished, int filesTotal, int bytesWritten, int bytesTotal, String currentPath
});




}
/// @nodoc
class _$ExtractProgressCopyWithImpl<$Res>
    implements $ExtractProgressCopyWith<$Res> {
  _$ExtractProgressCopyWithImpl(this._self, this._then);

  final ExtractProgress _self;
  final $Res Function(ExtractProgress) _then;

/// Create a copy of ExtractProgress
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? active = null,Object? filesFinished = null,Object? filesTotal = null,Object? bytesWritten = null,Object? bytesTotal = null,Object? currentPath = null,}) {
  return _then(ExtractProgress(
active: null == active ? _self.active : active // ignore: cast_nullable_to_non_nullable
as bool,filesFinished: null == filesFinished ? _self.filesFinished : filesFinished // ignore: cast_nullable_to_non_nullable
as int,filesTotal: null == filesTotal ? _self.filesTotal : filesTotal // ignore: cast_nullable_to_non_nullable
as int,bytesWritten: null == bytesWritten ? _self.bytesWritten : bytesWritten // ignore: cast_nullable_to_non_nullable
as int,bytesTotal: null == bytesTotal ? _self.bytesTotal : bytesTotal // ignore: cast_nullable_to_non_nullable
as int,currentPath: null == currentPath ? _self.currentPath : currentPath // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [ExtractProgress].
extension ExtractProgressPatterns on ExtractProgress {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ExtractProgress value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ExtractProgress() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ExtractProgress value)  $default,){
final _that = this;
switch (_that) {
case _ExtractProgress():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ExtractProgress value)?  $default,){
final _that = this;
switch (_that) {
case _ExtractProgress() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( bool active,  int filesFinished,  int filesTotal,  int bytesWritten,  int bytesTotal,  String currentPath)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ExtractProgress() when $default != null:
return $default(_that.active,_that.filesFinished,_that.filesTotal,_that.bytesWritten,_that.bytesTotal,_that.currentPath);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( bool active,  int filesFinished,  int filesTotal,  int bytesWritten,  int bytesTotal,  String currentPath)  $default,) {final _that = this;
switch (_that) {
case _ExtractProgress():
return $default(_that.active,_that.filesFinished,_that.filesTotal,_that.bytesWritten,_that.bytesTotal,_that.currentPath);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( bool active,  int filesFinished,  int filesTotal,  int bytesWritten,  int bytesTotal,  String currentPath)?  $default,) {final _that = this;
switch (_that) {
case _ExtractProgress() when $default != null:
return $default(_that.active,_that.filesFinished,_that.filesTotal,_that.bytesWritten,_that.bytesTotal,_that.currentPath);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _ExtractProgress extends ExtractProgress {
  const _ExtractProgress({this.active = false, this.filesFinished = 0, this.filesTotal = 0, this.bytesWritten = 0, this.bytesTotal = 0, this.currentPath = ''}): super._();
  factory _ExtractProgress.fromJson(Map<String, dynamic> json) => _$ExtractProgressFromJson(json);

@override@JsonKey() final  bool active;
@override@JsonKey() final  int filesFinished;
@override@JsonKey() final  int filesTotal;
@override@JsonKey() final  int bytesWritten;
@override@JsonKey() final  int bytesTotal;
@override@JsonKey() final  String currentPath;

/// Create a copy of ExtractProgress
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ExtractProgressCopyWith<_ExtractProgress> get copyWith => __$ExtractProgressCopyWithImpl<_ExtractProgress>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$ExtractProgressToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ExtractProgress&&(identical(other.active, active) || other.active == active)&&(identical(other.filesFinished, filesFinished) || other.filesFinished == filesFinished)&&(identical(other.filesTotal, filesTotal) || other.filesTotal == filesTotal)&&(identical(other.bytesWritten, bytesWritten) || other.bytesWritten == bytesWritten)&&(identical(other.bytesTotal, bytesTotal) || other.bytesTotal == bytesTotal)&&(identical(other.currentPath, currentPath) || other.currentPath == currentPath));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,active,filesFinished,filesTotal,bytesWritten,bytesTotal,currentPath);
}

@override
String toString() {
    return 'ExtractProgress(active: $active, filesFinished: $filesFinished, filesTotal: $filesTotal, bytesWritten: $bytesWritten, bytesTotal: $bytesTotal, currentPath: $currentPath)';
}


}

/// @nodoc
abstract mixin class _$ExtractProgressCopyWith<$Res> implements $ExtractProgressCopyWith<$Res> {
  factory _$ExtractProgressCopyWith(_ExtractProgress value, $Res Function(_ExtractProgress) _then) = __$ExtractProgressCopyWithImpl;
@override @useResult
$Res call({
 bool active, int filesFinished, int filesTotal, int bytesWritten, int bytesTotal, String currentPath
});




}
/// @nodoc
class __$ExtractProgressCopyWithImpl<$Res>
    implements _$ExtractProgressCopyWith<$Res> {
  __$ExtractProgressCopyWithImpl(this._self, this._then);

  final _ExtractProgress _self;
  final $Res Function(_ExtractProgress) _then;

/// Create a copy of ExtractProgress
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? active = null,Object? filesFinished = null,Object? filesTotal = null,Object? bytesWritten = null,Object? bytesTotal = null,Object? currentPath = null,}) {
  return _then(_ExtractProgress(
active: null == active ? _self.active : active // ignore: cast_nullable_to_non_nullable
as bool,filesFinished: null == filesFinished ? _self.filesFinished : filesFinished // ignore: cast_nullable_to_non_nullable
as int,filesTotal: null == filesTotal ? _self.filesTotal : filesTotal // ignore: cast_nullable_to_non_nullable
as int,bytesWritten: null == bytesWritten ? _self.bytesWritten : bytesWritten // ignore: cast_nullable_to_non_nullable
as int,bytesTotal: null == bytesTotal ? _self.bytesTotal : bytesTotal // ignore: cast_nullable_to_non_nullable
as int,currentPath: null == currentPath ? _self.currentPath : currentPath // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
