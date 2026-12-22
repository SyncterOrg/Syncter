// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'snapshot_summary.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$SnapshotSummary {

 String get id; DateTime get time; List<String> get paths; String get hostname; String get username; List<String> get tags;/// Files processed by the backup that created this version, from the
/// restic snapshot summary. Null for older snapshots without a summary.
@JsonKey(name: 'files') int? get fileCount;/// Bytes processed by the backup that created this version. Null for
/// older snapshots without a summary.
@JsonKey(name: 'size') int? get totalBytes;
/// Create a copy of SnapshotSummary
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SnapshotSummaryCopyWith<SnapshotSummary> get copyWith => _$SnapshotSummaryCopyWithImpl<SnapshotSummary>(this as SnapshotSummary, _$identity);

  /// Serializes this SnapshotSummary to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as SnapshotSummary;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SnapshotSummary&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.time, _this.time) || other.time == _this.time)&&const DeepCollectionEquality().equals(other.paths, _this.paths)&&(identical(other.hostname, _this.hostname) || other.hostname == _this.hostname)&&(identical(other.username, _this.username) || other.username == _this.username)&&const DeepCollectionEquality().equals(other.tags, _this.tags)&&(identical(other.fileCount, _this.fileCount) || other.fileCount == _this.fileCount)&&(identical(other.totalBytes, _this.totalBytes) || other.totalBytes == _this.totalBytes));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as SnapshotSummary;
  return Object.hash(runtimeType,_this.id,_this.time,const DeepCollectionEquality().hash(_this.paths),_this.hostname,_this.username,const DeepCollectionEquality().hash(_this.tags),_this.fileCount,_this.totalBytes);
}

@override
String toString() {
  final _this = this as SnapshotSummary;
  return 'SnapshotSummary(id: ${_this.id}, time: ${_this.time}, paths: ${_this.paths}, hostname: ${_this.hostname}, username: ${_this.username}, tags: ${_this.tags}, fileCount: ${_this.fileCount}, totalBytes: ${_this.totalBytes})';
}


}

/// @nodoc
abstract mixin class $SnapshotSummaryCopyWith<$Res>  {
  factory $SnapshotSummaryCopyWith(SnapshotSummary value, $Res Function(SnapshotSummary) _then) = _$SnapshotSummaryCopyWithImpl;
@useResult
$Res call({
 String id, DateTime time, List<String> paths, String hostname, String username, List<String> tags,@JsonKey(name: 'files') int? fileCount,@JsonKey(name: 'size') int? totalBytes
});




}
/// @nodoc
class _$SnapshotSummaryCopyWithImpl<$Res>
    implements $SnapshotSummaryCopyWith<$Res> {
  _$SnapshotSummaryCopyWithImpl(this._self, this._then);

  final SnapshotSummary _self;
  final $Res Function(SnapshotSummary) _then;

/// Create a copy of SnapshotSummary
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? time = null,Object? paths = null,Object? hostname = null,Object? username = null,Object? tags = null,Object? fileCount = freezed,Object? totalBytes = freezed,}) {
  return _then(SnapshotSummary(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,time: null == time ? _self.time : time // ignore: cast_nullable_to_non_nullable
as DateTime,paths: null == paths ? _self.paths : paths // ignore: cast_nullable_to_non_nullable
as List<String>,hostname: null == hostname ? _self.hostname : hostname // ignore: cast_nullable_to_non_nullable
as String,username: null == username ? _self.username : username // ignore: cast_nullable_to_non_nullable
as String,tags: null == tags ? _self.tags : tags // ignore: cast_nullable_to_non_nullable
as List<String>,fileCount: freezed == fileCount ? _self.fileCount : fileCount // ignore: cast_nullable_to_non_nullable
as int?,totalBytes: freezed == totalBytes ? _self.totalBytes : totalBytes // ignore: cast_nullable_to_non_nullable
as int?,
  ));
}

}


/// Adds pattern-matching-related methods to [SnapshotSummary].
extension SnapshotSummaryPatterns on SnapshotSummary {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _SnapshotSummary value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _SnapshotSummary() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _SnapshotSummary value)  $default,){
final _that = this;
switch (_that) {
case _SnapshotSummary():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _SnapshotSummary value)?  $default,){
final _that = this;
switch (_that) {
case _SnapshotSummary() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  DateTime time,  List<String> paths,  String hostname,  String username,  List<String> tags, @JsonKey(name: 'files')  int? fileCount, @JsonKey(name: 'size')  int? totalBytes)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _SnapshotSummary() when $default != null:
return $default(_that.id,_that.time,_that.paths,_that.hostname,_that.username,_that.tags,_that.fileCount,_that.totalBytes);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  DateTime time,  List<String> paths,  String hostname,  String username,  List<String> tags, @JsonKey(name: 'files')  int? fileCount, @JsonKey(name: 'size')  int? totalBytes)  $default,) {final _that = this;
switch (_that) {
case _SnapshotSummary():
return $default(_that.id,_that.time,_that.paths,_that.hostname,_that.username,_that.tags,_that.fileCount,_that.totalBytes);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  DateTime time,  List<String> paths,  String hostname,  String username,  List<String> tags, @JsonKey(name: 'files')  int? fileCount, @JsonKey(name: 'size')  int? totalBytes)?  $default,) {final _that = this;
switch (_that) {
case _SnapshotSummary() when $default != null:
return $default(_that.id,_that.time,_that.paths,_that.hostname,_that.username,_that.tags,_that.fileCount,_that.totalBytes);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _SnapshotSummary implements SnapshotSummary {
  const _SnapshotSummary({required this.id, required this.time,  List<String> paths = const [], this.hostname = '', this.username = '',  List<String> tags = const [], @JsonKey(name: 'files') this.fileCount, @JsonKey(name: 'size') this.totalBytes}): _paths = paths,_tags = tags;
  factory _SnapshotSummary.fromJson(Map<String, dynamic> json) => _$SnapshotSummaryFromJson(json);

@override final  String id;
@override final  DateTime time;
 final  List<String> _paths;
@override@JsonKey() List<String> get paths {
  if (_paths is EqualUnmodifiableListView) return _paths;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_paths);
}

@override@JsonKey() final  String hostname;
@override@JsonKey() final  String username;
 final  List<String> _tags;
@override@JsonKey() List<String> get tags {
  if (_tags is EqualUnmodifiableListView) return _tags;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_tags);
}

/// Files processed by the backup that created this version, from the
/// restic snapshot summary. Null for older snapshots without a summary.
@override@JsonKey(name: 'files') final  int? fileCount;
/// Bytes processed by the backup that created this version. Null for
/// older snapshots without a summary.
@override@JsonKey(name: 'size') final  int? totalBytes;

/// Create a copy of SnapshotSummary
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$SnapshotSummaryCopyWith<_SnapshotSummary> get copyWith => __$SnapshotSummaryCopyWithImpl<_SnapshotSummary>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$SnapshotSummaryToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _SnapshotSummary&&(identical(other.id, id) || other.id == id)&&(identical(other.time, time) || other.time == time)&&const DeepCollectionEquality().equals(other.paths, _paths)&&(identical(other.hostname, hostname) || other.hostname == hostname)&&(identical(other.username, username) || other.username == username)&&const DeepCollectionEquality().equals(other.tags, _tags)&&(identical(other.fileCount, fileCount) || other.fileCount == fileCount)&&(identical(other.totalBytes, totalBytes) || other.totalBytes == totalBytes));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,time,const DeepCollectionEquality().hash(_paths),hostname,username,const DeepCollectionEquality().hash(_tags),fileCount,totalBytes);
}

@override
String toString() {
    return 'SnapshotSummary(id: $id, time: $time, paths: $paths, hostname: $hostname, username: $username, tags: $tags, fileCount: $fileCount, totalBytes: $totalBytes)';
}


}

/// @nodoc
abstract mixin class _$SnapshotSummaryCopyWith<$Res> implements $SnapshotSummaryCopyWith<$Res> {
  factory _$SnapshotSummaryCopyWith(_SnapshotSummary value, $Res Function(_SnapshotSummary) _then) = __$SnapshotSummaryCopyWithImpl;
@override @useResult
$Res call({
 String id, DateTime time, List<String> paths, String hostname, String username, List<String> tags,@JsonKey(name: 'files') int? fileCount,@JsonKey(name: 'size') int? totalBytes
});




}
/// @nodoc
class __$SnapshotSummaryCopyWithImpl<$Res>
    implements _$SnapshotSummaryCopyWith<$Res> {
  __$SnapshotSummaryCopyWithImpl(this._self, this._then);

  final _SnapshotSummary _self;
  final $Res Function(_SnapshotSummary) _then;

/// Create a copy of SnapshotSummary
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? time = null,Object? paths = null,Object? hostname = null,Object? username = null,Object? tags = null,Object? fileCount = freezed,Object? totalBytes = freezed,}) {
  return _then(_SnapshotSummary(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,time: null == time ? _self.time : time // ignore: cast_nullable_to_non_nullable
as DateTime,paths: null == paths ? _self._paths : paths // ignore: cast_nullable_to_non_nullable
as List<String>,hostname: null == hostname ? _self.hostname : hostname // ignore: cast_nullable_to_non_nullable
as String,username: null == username ? _self.username : username // ignore: cast_nullable_to_non_nullable
as String,tags: null == tags ? _self._tags : tags // ignore: cast_nullable_to_non_nullable
as List<String>,fileCount: freezed == fileCount ? _self.fileCount : fileCount // ignore: cast_nullable_to_non_nullable
as int?,totalBytes: freezed == totalBytes ? _self.totalBytes : totalBytes // ignore: cast_nullable_to_non_nullable
as int?,
  ));
}


}

/// @nodoc
mixin _$DashboardStats {

 int get totalSnapshots;/// Packed (deduplicated) storage size in bytes. 0 if not yet fetched.
 int get totalSizeBytes; int get daysSinceLastBackup;/// Number of files in the latest snapshot. 0 if not yet fetched.
 int get totalFileCount;/// Compression space saving percentage. 0 if not applicable.
 double get compressionSpaceSaving;/// Compression ratio. 0 if not applicable.
 double get compressionRatio;/// Time of the newest snapshot, when one exists.
 DateTime? get lastBackupTime;/// Whether real stats have been loaded from the repository.
 bool get statsLoaded;
/// Create a copy of DashboardStats
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DashboardStatsCopyWith<DashboardStats> get copyWith => _$DashboardStatsCopyWithImpl<DashboardStats>(this as DashboardStats, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as DashboardStats;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DashboardStats&&(identical(other.totalSnapshots, _this.totalSnapshots) || other.totalSnapshots == _this.totalSnapshots)&&(identical(other.totalSizeBytes, _this.totalSizeBytes) || other.totalSizeBytes == _this.totalSizeBytes)&&(identical(other.daysSinceLastBackup, _this.daysSinceLastBackup) || other.daysSinceLastBackup == _this.daysSinceLastBackup)&&(identical(other.totalFileCount, _this.totalFileCount) || other.totalFileCount == _this.totalFileCount)&&(identical(other.compressionSpaceSaving, _this.compressionSpaceSaving) || other.compressionSpaceSaving == _this.compressionSpaceSaving)&&(identical(other.compressionRatio, _this.compressionRatio) || other.compressionRatio == _this.compressionRatio)&&(identical(other.lastBackupTime, _this.lastBackupTime) || other.lastBackupTime == _this.lastBackupTime)&&(identical(other.statsLoaded, _this.statsLoaded) || other.statsLoaded == _this.statsLoaded));
}


@override
int get hashCode {
  final _this = this as DashboardStats;
  return Object.hash(runtimeType,_this.totalSnapshots,_this.totalSizeBytes,_this.daysSinceLastBackup,_this.totalFileCount,_this.compressionSpaceSaving,_this.compressionRatio,_this.lastBackupTime,_this.statsLoaded);
}

@override
String toString() {
  final _this = this as DashboardStats;
  return 'DashboardStats(totalSnapshots: ${_this.totalSnapshots}, totalSizeBytes: ${_this.totalSizeBytes}, daysSinceLastBackup: ${_this.daysSinceLastBackup}, totalFileCount: ${_this.totalFileCount}, compressionSpaceSaving: ${_this.compressionSpaceSaving}, compressionRatio: ${_this.compressionRatio}, lastBackupTime: ${_this.lastBackupTime}, statsLoaded: ${_this.statsLoaded})';
}


}

/// @nodoc
abstract mixin class $DashboardStatsCopyWith<$Res>  {
  factory $DashboardStatsCopyWith(DashboardStats value, $Res Function(DashboardStats) _then) = _$DashboardStatsCopyWithImpl;
@useResult
$Res call({
 int totalSnapshots, int totalSizeBytes, int daysSinceLastBackup, int totalFileCount, double compressionSpaceSaving, double compressionRatio, DateTime? lastBackupTime, bool statsLoaded
});




}
/// @nodoc
class _$DashboardStatsCopyWithImpl<$Res>
    implements $DashboardStatsCopyWith<$Res> {
  _$DashboardStatsCopyWithImpl(this._self, this._then);

  final DashboardStats _self;
  final $Res Function(DashboardStats) _then;

/// Create a copy of DashboardStats
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? totalSnapshots = null,Object? totalSizeBytes = null,Object? daysSinceLastBackup = null,Object? totalFileCount = null,Object? compressionSpaceSaving = null,Object? compressionRatio = null,Object? lastBackupTime = freezed,Object? statsLoaded = null,}) {
  return _then(DashboardStats(
totalSnapshots: null == totalSnapshots ? _self.totalSnapshots : totalSnapshots // ignore: cast_nullable_to_non_nullable
as int,totalSizeBytes: null == totalSizeBytes ? _self.totalSizeBytes : totalSizeBytes // ignore: cast_nullable_to_non_nullable
as int,daysSinceLastBackup: null == daysSinceLastBackup ? _self.daysSinceLastBackup : daysSinceLastBackup // ignore: cast_nullable_to_non_nullable
as int,totalFileCount: null == totalFileCount ? _self.totalFileCount : totalFileCount // ignore: cast_nullable_to_non_nullable
as int,compressionSpaceSaving: null == compressionSpaceSaving ? _self.compressionSpaceSaving : compressionSpaceSaving // ignore: cast_nullable_to_non_nullable
as double,compressionRatio: null == compressionRatio ? _self.compressionRatio : compressionRatio // ignore: cast_nullable_to_non_nullable
as double,lastBackupTime: freezed == lastBackupTime ? _self.lastBackupTime : lastBackupTime // ignore: cast_nullable_to_non_nullable
as DateTime?,statsLoaded: null == statsLoaded ? _self.statsLoaded : statsLoaded // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

}


/// Adds pattern-matching-related methods to [DashboardStats].
extension DashboardStatsPatterns on DashboardStats {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _DashboardStats value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _DashboardStats() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _DashboardStats value)  $default,){
final _that = this;
switch (_that) {
case _DashboardStats():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _DashboardStats value)?  $default,){
final _that = this;
switch (_that) {
case _DashboardStats() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int totalSnapshots,  int totalSizeBytes,  int daysSinceLastBackup,  int totalFileCount,  double compressionSpaceSaving,  double compressionRatio,  DateTime? lastBackupTime,  bool statsLoaded)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _DashboardStats() when $default != null:
return $default(_that.totalSnapshots,_that.totalSizeBytes,_that.daysSinceLastBackup,_that.totalFileCount,_that.compressionSpaceSaving,_that.compressionRatio,_that.lastBackupTime,_that.statsLoaded);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int totalSnapshots,  int totalSizeBytes,  int daysSinceLastBackup,  int totalFileCount,  double compressionSpaceSaving,  double compressionRatio,  DateTime? lastBackupTime,  bool statsLoaded)  $default,) {final _that = this;
switch (_that) {
case _DashboardStats():
return $default(_that.totalSnapshots,_that.totalSizeBytes,_that.daysSinceLastBackup,_that.totalFileCount,_that.compressionSpaceSaving,_that.compressionRatio,_that.lastBackupTime,_that.statsLoaded);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int totalSnapshots,  int totalSizeBytes,  int daysSinceLastBackup,  int totalFileCount,  double compressionSpaceSaving,  double compressionRatio,  DateTime? lastBackupTime,  bool statsLoaded)?  $default,) {final _that = this;
switch (_that) {
case _DashboardStats() when $default != null:
return $default(_that.totalSnapshots,_that.totalSizeBytes,_that.daysSinceLastBackup,_that.totalFileCount,_that.compressionSpaceSaving,_that.compressionRatio,_that.lastBackupTime,_that.statsLoaded);case _:
  return null;

}
}

}

/// @nodoc


class _DashboardStats extends DashboardStats {
  const _DashboardStats({required this.totalSnapshots, this.totalSizeBytes = 0, required this.daysSinceLastBackup, this.totalFileCount = 0, this.compressionSpaceSaving = 0.0, this.compressionRatio = 0.0, this.lastBackupTime, this.statsLoaded = false}): super._();
  

@override final  int totalSnapshots;
/// Packed (deduplicated) storage size in bytes. 0 if not yet fetched.
@override@JsonKey() final  int totalSizeBytes;
@override final  int daysSinceLastBackup;
/// Number of files in the latest snapshot. 0 if not yet fetched.
@override@JsonKey() final  int totalFileCount;
/// Compression space saving percentage. 0 if not applicable.
@override@JsonKey() final  double compressionSpaceSaving;
/// Compression ratio. 0 if not applicable.
@override@JsonKey() final  double compressionRatio;
/// Time of the newest snapshot, when one exists.
@override final  DateTime? lastBackupTime;
/// Whether real stats have been loaded from the repository.
@override@JsonKey() final  bool statsLoaded;

/// Create a copy of DashboardStats
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$DashboardStatsCopyWith<_DashboardStats> get copyWith => __$DashboardStatsCopyWithImpl<_DashboardStats>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _DashboardStats&&(identical(other.totalSnapshots, totalSnapshots) || other.totalSnapshots == totalSnapshots)&&(identical(other.totalSizeBytes, totalSizeBytes) || other.totalSizeBytes == totalSizeBytes)&&(identical(other.daysSinceLastBackup, daysSinceLastBackup) || other.daysSinceLastBackup == daysSinceLastBackup)&&(identical(other.totalFileCount, totalFileCount) || other.totalFileCount == totalFileCount)&&(identical(other.compressionSpaceSaving, compressionSpaceSaving) || other.compressionSpaceSaving == compressionSpaceSaving)&&(identical(other.compressionRatio, compressionRatio) || other.compressionRatio == compressionRatio)&&(identical(other.lastBackupTime, lastBackupTime) || other.lastBackupTime == lastBackupTime)&&(identical(other.statsLoaded, statsLoaded) || other.statsLoaded == statsLoaded));
}


@override
int get hashCode {
    return Object.hash(runtimeType,totalSnapshots,totalSizeBytes,daysSinceLastBackup,totalFileCount,compressionSpaceSaving,compressionRatio,lastBackupTime,statsLoaded);
}

@override
String toString() {
    return 'DashboardStats(totalSnapshots: $totalSnapshots, totalSizeBytes: $totalSizeBytes, daysSinceLastBackup: $daysSinceLastBackup, totalFileCount: $totalFileCount, compressionSpaceSaving: $compressionSpaceSaving, compressionRatio: $compressionRatio, lastBackupTime: $lastBackupTime, statsLoaded: $statsLoaded)';
}


}

/// @nodoc
abstract mixin class _$DashboardStatsCopyWith<$Res> implements $DashboardStatsCopyWith<$Res> {
  factory _$DashboardStatsCopyWith(_DashboardStats value, $Res Function(_DashboardStats) _then) = __$DashboardStatsCopyWithImpl;
@override @useResult
$Res call({
 int totalSnapshots, int totalSizeBytes, int daysSinceLastBackup, int totalFileCount, double compressionSpaceSaving, double compressionRatio, DateTime? lastBackupTime, bool statsLoaded
});




}
/// @nodoc
class __$DashboardStatsCopyWithImpl<$Res>
    implements _$DashboardStatsCopyWith<$Res> {
  __$DashboardStatsCopyWithImpl(this._self, this._then);

  final _DashboardStats _self;
  final $Res Function(_DashboardStats) _then;

/// Create a copy of DashboardStats
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? totalSnapshots = null,Object? totalSizeBytes = null,Object? daysSinceLastBackup = null,Object? totalFileCount = null,Object? compressionSpaceSaving = null,Object? compressionRatio = null,Object? lastBackupTime = freezed,Object? statsLoaded = null,}) {
  return _then(_DashboardStats(
totalSnapshots: null == totalSnapshots ? _self.totalSnapshots : totalSnapshots // ignore: cast_nullable_to_non_nullable
as int,totalSizeBytes: null == totalSizeBytes ? _self.totalSizeBytes : totalSizeBytes // ignore: cast_nullable_to_non_nullable
as int,daysSinceLastBackup: null == daysSinceLastBackup ? _self.daysSinceLastBackup : daysSinceLastBackup // ignore: cast_nullable_to_non_nullable
as int,totalFileCount: null == totalFileCount ? _self.totalFileCount : totalFileCount // ignore: cast_nullable_to_non_nullable
as int,compressionSpaceSaving: null == compressionSpaceSaving ? _self.compressionSpaceSaving : compressionSpaceSaving // ignore: cast_nullable_to_non_nullable
as double,compressionRatio: null == compressionRatio ? _self.compressionRatio : compressionRatio // ignore: cast_nullable_to_non_nullable
as double,lastBackupTime: freezed == lastBackupTime ? _self.lastBackupTime : lastBackupTime // ignore: cast_nullable_to_non_nullable
as DateTime?,statsLoaded: null == statsLoaded ? _self.statsLoaded : statsLoaded // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

// dart format on
