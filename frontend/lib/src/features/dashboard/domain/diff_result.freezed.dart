// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'diff_result.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$DiffChange {

 String get path;/// One of: "+", "-", "U", "T" (added, removed, updated content, type changed).
 String get modifier;
/// Create a copy of DiffChange
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DiffChangeCopyWith<DiffChange> get copyWith => _$DiffChangeCopyWithImpl<DiffChange>(this as DiffChange, _$identity);

  /// Serializes this DiffChange to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as DiffChange;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiffChange&&(identical(other.path, _this.path) || other.path == _this.path)&&(identical(other.modifier, _this.modifier) || other.modifier == _this.modifier));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as DiffChange;
  return Object.hash(runtimeType,_this.path,_this.modifier);
}

@override
String toString() {
  final _this = this as DiffChange;
  return 'DiffChange(path: ${_this.path}, modifier: ${_this.modifier})';
}


}

/// @nodoc
abstract mixin class $DiffChangeCopyWith<$Res>  {
  factory $DiffChangeCopyWith(DiffChange value, $Res Function(DiffChange) _then) = _$DiffChangeCopyWithImpl;
@useResult
$Res call({
 String path, String modifier
});




}
/// @nodoc
class _$DiffChangeCopyWithImpl<$Res>
    implements $DiffChangeCopyWith<$Res> {
  _$DiffChangeCopyWithImpl(this._self, this._then);

  final DiffChange _self;
  final $Res Function(DiffChange) _then;

/// Create a copy of DiffChange
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? path = null,Object? modifier = null,}) {
  return _then(DiffChange(
path: null == path ? _self.path : path // ignore: cast_nullable_to_non_nullable
as String,modifier: null == modifier ? _self.modifier : modifier // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [DiffChange].
extension DiffChangePatterns on DiffChange {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _DiffChange value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _DiffChange() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _DiffChange value)  $default,){
final _that = this;
switch (_that) {
case _DiffChange():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _DiffChange value)?  $default,){
final _that = this;
switch (_that) {
case _DiffChange() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String path,  String modifier)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _DiffChange() when $default != null:
return $default(_that.path,_that.modifier);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String path,  String modifier)  $default,) {final _that = this;
switch (_that) {
case _DiffChange():
return $default(_that.path,_that.modifier);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String path,  String modifier)?  $default,) {final _that = this;
switch (_that) {
case _DiffChange() when $default != null:
return $default(_that.path,_that.modifier);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _DiffChange implements DiffChange {
  const _DiffChange({required this.path, required this.modifier});
  factory _DiffChange.fromJson(Map<String, dynamic> json) => _$DiffChangeFromJson(json);

@override final  String path;
/// One of: "+", "-", "U", "T" (added, removed, updated content, type changed).
@override final  String modifier;

/// Create a copy of DiffChange
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$DiffChangeCopyWith<_DiffChange> get copyWith => __$DiffChangeCopyWithImpl<_DiffChange>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$DiffChangeToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _DiffChange&&(identical(other.path, path) || other.path == path)&&(identical(other.modifier, modifier) || other.modifier == modifier));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,path,modifier);
}

@override
String toString() {
    return 'DiffChange(path: $path, modifier: $modifier)';
}


}

/// @nodoc
abstract mixin class _$DiffChangeCopyWith<$Res> implements $DiffChangeCopyWith<$Res> {
  factory _$DiffChangeCopyWith(_DiffChange value, $Res Function(_DiffChange) _then) = __$DiffChangeCopyWithImpl;
@override @useResult
$Res call({
 String path, String modifier
});




}
/// @nodoc
class __$DiffChangeCopyWithImpl<$Res>
    implements _$DiffChangeCopyWith<$Res> {
  __$DiffChangeCopyWithImpl(this._self, this._then);

  final _DiffChange _self;
  final $Res Function(_DiffChange) _then;

/// Create a copy of DiffChange
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? path = null,Object? modifier = null,}) {
  return _then(_DiffChange(
path: null == path ? _self.path : path // ignore: cast_nullable_to_non_nullable
as String,modifier: null == modifier ? _self.modifier : modifier // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}


/// @nodoc
mixin _$DiffStat {

 int get files; int get dirs; int get others; int get dataBlobs; int get treeBlobs; int get bytes;
/// Create a copy of DiffStat
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DiffStatCopyWith<DiffStat> get copyWith => _$DiffStatCopyWithImpl<DiffStat>(this as DiffStat, _$identity);

  /// Serializes this DiffStat to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as DiffStat;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiffStat&&(identical(other.files, _this.files) || other.files == _this.files)&&(identical(other.dirs, _this.dirs) || other.dirs == _this.dirs)&&(identical(other.others, _this.others) || other.others == _this.others)&&(identical(other.dataBlobs, _this.dataBlobs) || other.dataBlobs == _this.dataBlobs)&&(identical(other.treeBlobs, _this.treeBlobs) || other.treeBlobs == _this.treeBlobs)&&(identical(other.bytes, _this.bytes) || other.bytes == _this.bytes));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as DiffStat;
  return Object.hash(runtimeType,_this.files,_this.dirs,_this.others,_this.dataBlobs,_this.treeBlobs,_this.bytes);
}

@override
String toString() {
  final _this = this as DiffStat;
  return 'DiffStat(files: ${_this.files}, dirs: ${_this.dirs}, others: ${_this.others}, dataBlobs: ${_this.dataBlobs}, treeBlobs: ${_this.treeBlobs}, bytes: ${_this.bytes})';
}


}

/// @nodoc
abstract mixin class $DiffStatCopyWith<$Res>  {
  factory $DiffStatCopyWith(DiffStat value, $Res Function(DiffStat) _then) = _$DiffStatCopyWithImpl;
@useResult
$Res call({
 int files, int dirs, int others, int dataBlobs, int treeBlobs, int bytes
});




}
/// @nodoc
class _$DiffStatCopyWithImpl<$Res>
    implements $DiffStatCopyWith<$Res> {
  _$DiffStatCopyWithImpl(this._self, this._then);

  final DiffStat _self;
  final $Res Function(DiffStat) _then;

/// Create a copy of DiffStat
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? files = null,Object? dirs = null,Object? others = null,Object? dataBlobs = null,Object? treeBlobs = null,Object? bytes = null,}) {
  return _then(DiffStat(
files: null == files ? _self.files : files // ignore: cast_nullable_to_non_nullable
as int,dirs: null == dirs ? _self.dirs : dirs // ignore: cast_nullable_to_non_nullable
as int,others: null == others ? _self.others : others // ignore: cast_nullable_to_non_nullable
as int,dataBlobs: null == dataBlobs ? _self.dataBlobs : dataBlobs // ignore: cast_nullable_to_non_nullable
as int,treeBlobs: null == treeBlobs ? _self.treeBlobs : treeBlobs // ignore: cast_nullable_to_non_nullable
as int,bytes: null == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as int,
  ));
}

}


/// Adds pattern-matching-related methods to [DiffStat].
extension DiffStatPatterns on DiffStat {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _DiffStat value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _DiffStat() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _DiffStat value)  $default,){
final _that = this;
switch (_that) {
case _DiffStat():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _DiffStat value)?  $default,){
final _that = this;
switch (_that) {
case _DiffStat() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int files,  int dirs,  int others,  int dataBlobs,  int treeBlobs,  int bytes)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _DiffStat() when $default != null:
return $default(_that.files,_that.dirs,_that.others,_that.dataBlobs,_that.treeBlobs,_that.bytes);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int files,  int dirs,  int others,  int dataBlobs,  int treeBlobs,  int bytes)  $default,) {final _that = this;
switch (_that) {
case _DiffStat():
return $default(_that.files,_that.dirs,_that.others,_that.dataBlobs,_that.treeBlobs,_that.bytes);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int files,  int dirs,  int others,  int dataBlobs,  int treeBlobs,  int bytes)?  $default,) {final _that = this;
switch (_that) {
case _DiffStat() when $default != null:
return $default(_that.files,_that.dirs,_that.others,_that.dataBlobs,_that.treeBlobs,_that.bytes);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _DiffStat implements DiffStat {
  const _DiffStat({this.files = 0, this.dirs = 0, this.others = 0, this.dataBlobs = 0, this.treeBlobs = 0, this.bytes = 0});
  factory _DiffStat.fromJson(Map<String, dynamic> json) => _$DiffStatFromJson(json);

@override@JsonKey() final  int files;
@override@JsonKey() final  int dirs;
@override@JsonKey() final  int others;
@override@JsonKey() final  int dataBlobs;
@override@JsonKey() final  int treeBlobs;
@override@JsonKey() final  int bytes;

/// Create a copy of DiffStat
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$DiffStatCopyWith<_DiffStat> get copyWith => __$DiffStatCopyWithImpl<_DiffStat>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$DiffStatToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _DiffStat&&(identical(other.files, files) || other.files == files)&&(identical(other.dirs, dirs) || other.dirs == dirs)&&(identical(other.others, others) || other.others == others)&&(identical(other.dataBlobs, dataBlobs) || other.dataBlobs == dataBlobs)&&(identical(other.treeBlobs, treeBlobs) || other.treeBlobs == treeBlobs)&&(identical(other.bytes, bytes) || other.bytes == bytes));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,files,dirs,others,dataBlobs,treeBlobs,bytes);
}

@override
String toString() {
    return 'DiffStat(files: $files, dirs: $dirs, others: $others, dataBlobs: $dataBlobs, treeBlobs: $treeBlobs, bytes: $bytes)';
}


}

/// @nodoc
abstract mixin class _$DiffStatCopyWith<$Res> implements $DiffStatCopyWith<$Res> {
  factory _$DiffStatCopyWith(_DiffStat value, $Res Function(_DiffStat) _then) = __$DiffStatCopyWithImpl;
@override @useResult
$Res call({
 int files, int dirs, int others, int dataBlobs, int treeBlobs, int bytes
});




}
/// @nodoc
class __$DiffStatCopyWithImpl<$Res>
    implements _$DiffStatCopyWith<$Res> {
  __$DiffStatCopyWithImpl(this._self, this._then);

  final _DiffStat _self;
  final $Res Function(_DiffStat) _then;

/// Create a copy of DiffStat
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? files = null,Object? dirs = null,Object? others = null,Object? dataBlobs = null,Object? treeBlobs = null,Object? bytes = null,}) {
  return _then(_DiffStat(
files: null == files ? _self.files : files // ignore: cast_nullable_to_non_nullable
as int,dirs: null == dirs ? _self.dirs : dirs // ignore: cast_nullable_to_non_nullable
as int,others: null == others ? _self.others : others // ignore: cast_nullable_to_non_nullable
as int,dataBlobs: null == dataBlobs ? _self.dataBlobs : dataBlobs // ignore: cast_nullable_to_non_nullable
as int,treeBlobs: null == treeBlobs ? _self.treeBlobs : treeBlobs // ignore: cast_nullable_to_non_nullable
as int,bytes: null == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}


/// @nodoc
mixin _$DiffStats {

 int get changedFiles; DiffStat get added; DiffStat get removed;
/// Create a copy of DiffStats
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DiffStatsCopyWith<DiffStats> get copyWith => _$DiffStatsCopyWithImpl<DiffStats>(this as DiffStats, _$identity);

  /// Serializes this DiffStats to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as DiffStats;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiffStats&&(identical(other.changedFiles, _this.changedFiles) || other.changedFiles == _this.changedFiles)&&(identical(other.added, _this.added) || other.added == _this.added)&&(identical(other.removed, _this.removed) || other.removed == _this.removed));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as DiffStats;
  return Object.hash(runtimeType,_this.changedFiles,_this.added,_this.removed);
}

@override
String toString() {
  final _this = this as DiffStats;
  return 'DiffStats(changedFiles: ${_this.changedFiles}, added: ${_this.added}, removed: ${_this.removed})';
}


}

/// @nodoc
abstract mixin class $DiffStatsCopyWith<$Res>  {
  factory $DiffStatsCopyWith(DiffStats value, $Res Function(DiffStats) _then) = _$DiffStatsCopyWithImpl;
@useResult
$Res call({
 int changedFiles, DiffStat added, DiffStat removed
});


$DiffStatCopyWith<$Res> get added;$DiffStatCopyWith<$Res> get removed;

}
/// @nodoc
class _$DiffStatsCopyWithImpl<$Res>
    implements $DiffStatsCopyWith<$Res> {
  _$DiffStatsCopyWithImpl(this._self, this._then);

  final DiffStats _self;
  final $Res Function(DiffStats) _then;

/// Create a copy of DiffStats
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? changedFiles = null,Object? added = null,Object? removed = null,}) {
  return _then(DiffStats(
changedFiles: null == changedFiles ? _self.changedFiles : changedFiles // ignore: cast_nullable_to_non_nullable
as int,added: null == added ? _self.added : added // ignore: cast_nullable_to_non_nullable
as DiffStat,removed: null == removed ? _self.removed : removed // ignore: cast_nullable_to_non_nullable
as DiffStat,
  ));
}
/// Create a copy of DiffStats
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$DiffStatCopyWith<$Res> get added {
  
  return $DiffStatCopyWith<$Res>(_self.added, (value) {
    return _then(_self.copyWith(added: value));
  });
}/// Create a copy of DiffStats
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$DiffStatCopyWith<$Res> get removed {
  
  return $DiffStatCopyWith<$Res>(_self.removed, (value) {
    return _then(_self.copyWith(removed: value));
  });
}
}


/// Adds pattern-matching-related methods to [DiffStats].
extension DiffStatsPatterns on DiffStats {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _DiffStats value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _DiffStats() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _DiffStats value)  $default,){
final _that = this;
switch (_that) {
case _DiffStats():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _DiffStats value)?  $default,){
final _that = this;
switch (_that) {
case _DiffStats() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int changedFiles,  DiffStat added,  DiffStat removed)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _DiffStats() when $default != null:
return $default(_that.changedFiles,_that.added,_that.removed);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int changedFiles,  DiffStat added,  DiffStat removed)  $default,) {final _that = this;
switch (_that) {
case _DiffStats():
return $default(_that.changedFiles,_that.added,_that.removed);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int changedFiles,  DiffStat added,  DiffStat removed)?  $default,) {final _that = this;
switch (_that) {
case _DiffStats() when $default != null:
return $default(_that.changedFiles,_that.added,_that.removed);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _DiffStats implements DiffStats {
  const _DiffStats({this.changedFiles = 0, required this.added, required this.removed});
  factory _DiffStats.fromJson(Map<String, dynamic> json) => _$DiffStatsFromJson(json);

@override@JsonKey() final  int changedFiles;
@override final  DiffStat added;
@override final  DiffStat removed;

/// Create a copy of DiffStats
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$DiffStatsCopyWith<_DiffStats> get copyWith => __$DiffStatsCopyWithImpl<_DiffStats>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$DiffStatsToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _DiffStats&&(identical(other.changedFiles, changedFiles) || other.changedFiles == changedFiles)&&(identical(other.added, added) || other.added == added)&&(identical(other.removed, removed) || other.removed == removed));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,changedFiles,added,removed);
}

@override
String toString() {
    return 'DiffStats(changedFiles: $changedFiles, added: $added, removed: $removed)';
}


}

/// @nodoc
abstract mixin class _$DiffStatsCopyWith<$Res> implements $DiffStatsCopyWith<$Res> {
  factory _$DiffStatsCopyWith(_DiffStats value, $Res Function(_DiffStats) _then) = __$DiffStatsCopyWithImpl;
@override @useResult
$Res call({
 int changedFiles, DiffStat added, DiffStat removed
});


@override $DiffStatCopyWith<$Res> get added;@override $DiffStatCopyWith<$Res> get removed;

}
/// @nodoc
class __$DiffStatsCopyWithImpl<$Res>
    implements _$DiffStatsCopyWith<$Res> {
  __$DiffStatsCopyWithImpl(this._self, this._then);

  final _DiffStats _self;
  final $Res Function(_DiffStats) _then;

/// Create a copy of DiffStats
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? changedFiles = null,Object? added = null,Object? removed = null,}) {
  return _then(_DiffStats(
changedFiles: null == changedFiles ? _self.changedFiles : changedFiles // ignore: cast_nullable_to_non_nullable
as int,added: null == added ? _self.added : added // ignore: cast_nullable_to_non_nullable
as DiffStat,removed: null == removed ? _self.removed : removed // ignore: cast_nullable_to_non_nullable
as DiffStat,
  ));
}

/// Create a copy of DiffStats
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$DiffStatCopyWith<$Res> get added {
  
  return $DiffStatCopyWith<$Res>(_self.added, (value) {
    return _then(_self.copyWith(added: value));
  });
}/// Create a copy of DiffStats
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$DiffStatCopyWith<$Res> get removed {
  
  return $DiffStatCopyWith<$Res>(_self.removed, (value) {
    return _then(_self.copyWith(removed: value));
  });
}
}


/// @nodoc
mixin _$DiffResult {

 List<DiffChange> get changes; DiffStats get stats;
/// Create a copy of DiffResult
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DiffResultCopyWith<DiffResult> get copyWith => _$DiffResultCopyWithImpl<DiffResult>(this as DiffResult, _$identity);

  /// Serializes this DiffResult to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as DiffResult;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DiffResult&&const DeepCollectionEquality().equals(other.changes, _this.changes)&&(identical(other.stats, _this.stats) || other.stats == _this.stats));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as DiffResult;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.changes),_this.stats);
}

@override
String toString() {
  final _this = this as DiffResult;
  return 'DiffResult(changes: ${_this.changes}, stats: ${_this.stats})';
}


}

/// @nodoc
abstract mixin class $DiffResultCopyWith<$Res>  {
  factory $DiffResultCopyWith(DiffResult value, $Res Function(DiffResult) _then) = _$DiffResultCopyWithImpl;
@useResult
$Res call({
 List<DiffChange> changes, DiffStats stats
});


$DiffStatsCopyWith<$Res> get stats;

}
/// @nodoc
class _$DiffResultCopyWithImpl<$Res>
    implements $DiffResultCopyWith<$Res> {
  _$DiffResultCopyWithImpl(this._self, this._then);

  final DiffResult _self;
  final $Res Function(DiffResult) _then;

/// Create a copy of DiffResult
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? changes = null,Object? stats = null,}) {
  return _then(DiffResult(
changes: null == changes ? _self.changes : changes // ignore: cast_nullable_to_non_nullable
as List<DiffChange>,stats: null == stats ? _self.stats : stats // ignore: cast_nullable_to_non_nullable
as DiffStats,
  ));
}
/// Create a copy of DiffResult
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$DiffStatsCopyWith<$Res> get stats {
  
  return $DiffStatsCopyWith<$Res>(_self.stats, (value) {
    return _then(_self.copyWith(stats: value));
  });
}
}


/// Adds pattern-matching-related methods to [DiffResult].
extension DiffResultPatterns on DiffResult {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _DiffResult value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _DiffResult() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _DiffResult value)  $default,){
final _that = this;
switch (_that) {
case _DiffResult():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _DiffResult value)?  $default,){
final _that = this;
switch (_that) {
case _DiffResult() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( List<DiffChange> changes,  DiffStats stats)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _DiffResult() when $default != null:
return $default(_that.changes,_that.stats);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( List<DiffChange> changes,  DiffStats stats)  $default,) {final _that = this;
switch (_that) {
case _DiffResult():
return $default(_that.changes,_that.stats);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( List<DiffChange> changes,  DiffStats stats)?  $default,) {final _that = this;
switch (_that) {
case _DiffResult() when $default != null:
return $default(_that.changes,_that.stats);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _DiffResult extends DiffResult {
  const _DiffResult({ List<DiffChange> changes = const [], required this.stats}): _changes = changes,super._();
  factory _DiffResult.fromJson(Map<String, dynamic> json) => _$DiffResultFromJson(json);

 final  List<DiffChange> _changes;
@override@JsonKey() List<DiffChange> get changes {
  if (_changes is EqualUnmodifiableListView) return _changes;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_changes);
}

@override final  DiffStats stats;

/// Create a copy of DiffResult
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$DiffResultCopyWith<_DiffResult> get copyWith => __$DiffResultCopyWithImpl<_DiffResult>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$DiffResultToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _DiffResult&&const DeepCollectionEquality().equals(other.changes, _changes)&&(identical(other.stats, stats) || other.stats == stats));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(_changes),stats);
}

@override
String toString() {
    return 'DiffResult(changes: $changes, stats: $stats)';
}


}

/// @nodoc
abstract mixin class _$DiffResultCopyWith<$Res> implements $DiffResultCopyWith<$Res> {
  factory _$DiffResultCopyWith(_DiffResult value, $Res Function(_DiffResult) _then) = __$DiffResultCopyWithImpl;
@override @useResult
$Res call({
 List<DiffChange> changes, DiffStats stats
});


@override $DiffStatsCopyWith<$Res> get stats;

}
/// @nodoc
class __$DiffResultCopyWithImpl<$Res>
    implements _$DiffResultCopyWith<$Res> {
  __$DiffResultCopyWithImpl(this._self, this._then);

  final _DiffResult _self;
  final $Res Function(_DiffResult) _then;

/// Create a copy of DiffResult
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? changes = null,Object? stats = null,}) {
  return _then(_DiffResult(
changes: null == changes ? _self._changes : changes // ignore: cast_nullable_to_non_nullable
as List<DiffChange>,stats: null == stats ? _self.stats : stats // ignore: cast_nullable_to_non_nullable
as DiffStats,
  ));
}

/// Create a copy of DiffResult
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$DiffStatsCopyWith<$Res> get stats {
  
  return $DiffStatsCopyWith<$Res>(_self.stats, (value) {
    return _then(_self.copyWith(stats: value));
  });
}
}

// dart format on
