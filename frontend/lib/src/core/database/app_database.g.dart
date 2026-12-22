// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $RepositoriesTable extends Repositories
    with TableInfo<$RepositoriesTable, Repository> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RepositoriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pathMeta = const VerificationMeta('path');
  @override
  late final GeneratedColumn<String> path = GeneratedColumn<String>(
    'path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _passwordMeta = const VerificationMeta(
    'password',
  );
  @override
  late final GeneratedColumn<String> password = GeneratedColumn<String>(
    'password',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rcloneConfigMeta = const VerificationMeta(
    'rcloneConfig',
  );
  @override
  late final GeneratedColumn<String> rcloneConfig = GeneratedColumn<String>(
    'rclone_config',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('local'),
  );
  static const VerificationMeta _remoteNameMeta = const VerificationMeta(
    'remoteName',
  );
  @override
  late final GeneratedColumn<String> remoteName = GeneratedColumn<String>(
    'remote_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _defaultCompressionMeta =
      const VerificationMeta('defaultCompression');
  @override
  late final GeneratedColumn<String> defaultCompression =
      GeneratedColumn<String>(
        'default_compression',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const Constant(''),
      );
  static const VerificationMeta _connectionIdMeta = const VerificationMeta(
    'connectionId',
  );
  @override
  late final GeneratedColumn<String> connectionId = GeneratedColumn<String>(
    'connection_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _excludeJsonMeta = const VerificationMeta(
    'excludeJson',
  );
  @override
  late final GeneratedColumn<String> excludeJson = GeneratedColumn<String>(
    'exclude_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    path,
    password,
    rcloneConfig,
    type,
    remoteName,
    defaultCompression,
    connectionId,
    excludeJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'repositories';
  @override
  VerificationContext validateIntegrity(
    Insertable<Repository> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('path')) {
      context.handle(
        _pathMeta,
        path.isAcceptableOrUnknown(data['path']!, _pathMeta),
      );
    } else if (isInserting) {
      context.missing(_pathMeta);
    }
    if (data.containsKey('password')) {
      context.handle(
        _passwordMeta,
        password.isAcceptableOrUnknown(data['password']!, _passwordMeta),
      );
    } else if (isInserting) {
      context.missing(_passwordMeta);
    }
    if (data.containsKey('rclone_config')) {
      context.handle(
        _rcloneConfigMeta,
        rcloneConfig.isAcceptableOrUnknown(
          data['rclone_config']!,
          _rcloneConfigMeta,
        ),
      );
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    }
    if (data.containsKey('remote_name')) {
      context.handle(
        _remoteNameMeta,
        remoteName.isAcceptableOrUnknown(data['remote_name']!, _remoteNameMeta),
      );
    }
    if (data.containsKey('default_compression')) {
      context.handle(
        _defaultCompressionMeta,
        defaultCompression.isAcceptableOrUnknown(
          data['default_compression']!,
          _defaultCompressionMeta,
        ),
      );
    }
    if (data.containsKey('connection_id')) {
      context.handle(
        _connectionIdMeta,
        connectionId.isAcceptableOrUnknown(
          data['connection_id']!,
          _connectionIdMeta,
        ),
      );
    }
    if (data.containsKey('exclude_json')) {
      context.handle(
        _excludeJsonMeta,
        excludeJson.isAcceptableOrUnknown(
          data['exclude_json']!,
          _excludeJsonMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Repository map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Repository(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      path: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}path'],
      )!,
      password: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}password'],
      )!,
      rcloneConfig: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rclone_config'],
      ),
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      remoteName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}remote_name'],
      )!,
      defaultCompression: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}default_compression'],
      )!,
      connectionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}connection_id'],
      ),
      excludeJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}exclude_json'],
      )!,
    );
  }

  @override
  $RepositoriesTable createAlias(String alias) {
    return $RepositoriesTable(attachedDatabase, alias);
  }
}

class Repository extends DataClass implements Insertable<Repository> {
  final String id;
  final String name;
  final String path;
  final String password;
  final String? rcloneConfig;
  final String type;
  final String remoteName;
  final String defaultCompression;
  final String? connectionId;
  final String excludeJson;
  const Repository({
    required this.id,
    required this.name,
    required this.path,
    required this.password,
    this.rcloneConfig,
    required this.type,
    required this.remoteName,
    required this.defaultCompression,
    this.connectionId,
    required this.excludeJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['path'] = Variable<String>(path);
    map['password'] = Variable<String>(password);
    if (!nullToAbsent || rcloneConfig != null) {
      map['rclone_config'] = Variable<String>(rcloneConfig);
    }
    map['type'] = Variable<String>(type);
    map['remote_name'] = Variable<String>(remoteName);
    map['default_compression'] = Variable<String>(defaultCompression);
    if (!nullToAbsent || connectionId != null) {
      map['connection_id'] = Variable<String>(connectionId);
    }
    map['exclude_json'] = Variable<String>(excludeJson);
    return map;
  }

  RepositoriesCompanion toCompanion(bool nullToAbsent) {
    return RepositoriesCompanion(
      id: Value(id),
      name: Value(name),
      path: Value(path),
      password: Value(password),
      rcloneConfig: rcloneConfig == null && nullToAbsent
          ? const Value.absent()
          : Value(rcloneConfig),
      type: Value(type),
      remoteName: Value(remoteName),
      defaultCompression: Value(defaultCompression),
      connectionId: connectionId == null && nullToAbsent
          ? const Value.absent()
          : Value(connectionId),
      excludeJson: Value(excludeJson),
    );
  }

  factory Repository.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Repository(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      path: serializer.fromJson<String>(json['path']),
      password: serializer.fromJson<String>(json['password']),
      rcloneConfig: serializer.fromJson<String?>(json['rcloneConfig']),
      type: serializer.fromJson<String>(json['type']),
      remoteName: serializer.fromJson<String>(json['remoteName']),
      defaultCompression: serializer.fromJson<String>(
        json['defaultCompression'],
      ),
      connectionId: serializer.fromJson<String?>(json['connectionId']),
      excludeJson: serializer.fromJson<String>(json['excludeJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'path': serializer.toJson<String>(path),
      'password': serializer.toJson<String>(password),
      'rcloneConfig': serializer.toJson<String?>(rcloneConfig),
      'type': serializer.toJson<String>(type),
      'remoteName': serializer.toJson<String>(remoteName),
      'defaultCompression': serializer.toJson<String>(defaultCompression),
      'connectionId': serializer.toJson<String?>(connectionId),
      'excludeJson': serializer.toJson<String>(excludeJson),
    };
  }

  Repository copyWith({
    String? id,
    String? name,
    String? path,
    String? password,
    Value<String?> rcloneConfig = const Value.absent(),
    String? type,
    String? remoteName,
    String? defaultCompression,
    Value<String?> connectionId = const Value.absent(),
    String? excludeJson,
  }) => Repository(
    id: id ?? this.id,
    name: name ?? this.name,
    path: path ?? this.path,
    password: password ?? this.password,
    rcloneConfig: rcloneConfig.present ? rcloneConfig.value : this.rcloneConfig,
    type: type ?? this.type,
    remoteName: remoteName ?? this.remoteName,
    defaultCompression: defaultCompression ?? this.defaultCompression,
    connectionId: connectionId.present ? connectionId.value : this.connectionId,
    excludeJson: excludeJson ?? this.excludeJson,
  );
  Repository copyWithCompanion(RepositoriesCompanion data) {
    return Repository(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      path: data.path.present ? data.path.value : this.path,
      password: data.password.present ? data.password.value : this.password,
      rcloneConfig: data.rcloneConfig.present
          ? data.rcloneConfig.value
          : this.rcloneConfig,
      type: data.type.present ? data.type.value : this.type,
      remoteName: data.remoteName.present
          ? data.remoteName.value
          : this.remoteName,
      defaultCompression: data.defaultCompression.present
          ? data.defaultCompression.value
          : this.defaultCompression,
      connectionId: data.connectionId.present
          ? data.connectionId.value
          : this.connectionId,
      excludeJson: data.excludeJson.present
          ? data.excludeJson.value
          : this.excludeJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Repository(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('path: $path, ')
          ..write('password: $password, ')
          ..write('rcloneConfig: $rcloneConfig, ')
          ..write('type: $type, ')
          ..write('remoteName: $remoteName, ')
          ..write('defaultCompression: $defaultCompression, ')
          ..write('connectionId: $connectionId, ')
          ..write('excludeJson: $excludeJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    path,
    password,
    rcloneConfig,
    type,
    remoteName,
    defaultCompression,
    connectionId,
    excludeJson,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Repository &&
          other.id == this.id &&
          other.name == this.name &&
          other.path == this.path &&
          other.password == this.password &&
          other.rcloneConfig == this.rcloneConfig &&
          other.type == this.type &&
          other.remoteName == this.remoteName &&
          other.defaultCompression == this.defaultCompression &&
          other.connectionId == this.connectionId &&
          other.excludeJson == this.excludeJson);
}

class RepositoriesCompanion extends UpdateCompanion<Repository> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> path;
  final Value<String> password;
  final Value<String?> rcloneConfig;
  final Value<String> type;
  final Value<String> remoteName;
  final Value<String> defaultCompression;
  final Value<String?> connectionId;
  final Value<String> excludeJson;
  final Value<int> rowid;
  const RepositoriesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.path = const Value.absent(),
    this.password = const Value.absent(),
    this.rcloneConfig = const Value.absent(),
    this.type = const Value.absent(),
    this.remoteName = const Value.absent(),
    this.defaultCompression = const Value.absent(),
    this.connectionId = const Value.absent(),
    this.excludeJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RepositoriesCompanion.insert({
    required String id,
    required String name,
    required String path,
    required String password,
    this.rcloneConfig = const Value.absent(),
    this.type = const Value.absent(),
    this.remoteName = const Value.absent(),
    this.defaultCompression = const Value.absent(),
    this.connectionId = const Value.absent(),
    this.excludeJson = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       path = Value(path),
       password = Value(password);
  static Insertable<Repository> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? path,
    Expression<String>? password,
    Expression<String>? rcloneConfig,
    Expression<String>? type,
    Expression<String>? remoteName,
    Expression<String>? defaultCompression,
    Expression<String>? connectionId,
    Expression<String>? excludeJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (path != null) 'path': path,
      if (password != null) 'password': password,
      if (rcloneConfig != null) 'rclone_config': rcloneConfig,
      if (type != null) 'type': type,
      if (remoteName != null) 'remote_name': remoteName,
      if (defaultCompression != null) 'default_compression': defaultCompression,
      if (connectionId != null) 'connection_id': connectionId,
      if (excludeJson != null) 'exclude_json': excludeJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RepositoriesCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? path,
    Value<String>? password,
    Value<String?>? rcloneConfig,
    Value<String>? type,
    Value<String>? remoteName,
    Value<String>? defaultCompression,
    Value<String?>? connectionId,
    Value<String>? excludeJson,
    Value<int>? rowid,
  }) {
    return RepositoriesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      path: path ?? this.path,
      password: password ?? this.password,
      rcloneConfig: rcloneConfig ?? this.rcloneConfig,
      type: type ?? this.type,
      remoteName: remoteName ?? this.remoteName,
      defaultCompression: defaultCompression ?? this.defaultCompression,
      connectionId: connectionId ?? this.connectionId,
      excludeJson: excludeJson ?? this.excludeJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (path.present) {
      map['path'] = Variable<String>(path.value);
    }
    if (password.present) {
      map['password'] = Variable<String>(password.value);
    }
    if (rcloneConfig.present) {
      map['rclone_config'] = Variable<String>(rcloneConfig.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (remoteName.present) {
      map['remote_name'] = Variable<String>(remoteName.value);
    }
    if (defaultCompression.present) {
      map['default_compression'] = Variable<String>(defaultCompression.value);
    }
    if (connectionId.present) {
      map['connection_id'] = Variable<String>(connectionId.value);
    }
    if (excludeJson.present) {
      map['exclude_json'] = Variable<String>(excludeJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RepositoriesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('path: $path, ')
          ..write('password: $password, ')
          ..write('rcloneConfig: $rcloneConfig, ')
          ..write('type: $type, ')
          ..write('remoteName: $remoteName, ')
          ..write('defaultCompression: $defaultCompression, ')
          ..write('connectionId: $connectionId, ')
          ..write('excludeJson: $excludeJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AppPreferencesTable extends AppPreferences
    with TableInfo<$AppPreferencesTable, AppPreference> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AppPreferencesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'app_preferences';
  @override
  VerificationContext validateIntegrity(
    Insertable<AppPreference> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  AppPreference map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AppPreference(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $AppPreferencesTable createAlias(String alias) {
    return $AppPreferencesTable(attachedDatabase, alias);
  }
}

class AppPreference extends DataClass implements Insertable<AppPreference> {
  final String key;
  final String value;
  const AppPreference({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  AppPreferencesCompanion toCompanion(bool nullToAbsent) {
    return AppPreferencesCompanion(key: Value(key), value: Value(value));
  }

  factory AppPreference.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AppPreference(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  AppPreference copyWith({String? key, String? value}) =>
      AppPreference(key: key ?? this.key, value: value ?? this.value);
  AppPreference copyWithCompanion(AppPreferencesCompanion data) {
    return AppPreference(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AppPreference(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AppPreference &&
          other.key == this.key &&
          other.value == this.value);
}

class AppPreferencesCompanion extends UpdateCompanion<AppPreference> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const AppPreferencesCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AppPreferencesCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<AppPreference> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AppPreferencesCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return AppPreferencesCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AppPreferencesCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncSessionsTable extends SyncSessions
    with TableInfo<$SyncSessionsTable, SyncSession> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncSessionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _serverUrlMeta = const VerificationMeta(
    'serverUrl',
  );
  @override
  late final GeneratedColumn<String> serverUrl = GeneratedColumn<String>(
    'server_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tokenMeta = const VerificationMeta('token');
  @override
  late final GeneratedColumn<String> token = GeneratedColumn<String>(
    'token',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  @override
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _emailMeta = const VerificationMeta('email');
  @override
  late final GeneratedColumn<String> email = GeneratedColumn<String>(
    'email',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _expiresAtMeta = const VerificationMeta(
    'expiresAt',
  );
  @override
  late final GeneratedColumn<int> expiresAt = GeneratedColumn<int>(
    'expires_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    serverUrl,
    token,
    userId,
    email,
    expiresAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_sessions';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncSession> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('server_url')) {
      context.handle(
        _serverUrlMeta,
        serverUrl.isAcceptableOrUnknown(data['server_url']!, _serverUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_serverUrlMeta);
    }
    if (data.containsKey('token')) {
      context.handle(
        _tokenMeta,
        token.isAcceptableOrUnknown(data['token']!, _tokenMeta),
      );
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    }
    if (data.containsKey('email')) {
      context.handle(
        _emailMeta,
        email.isAcceptableOrUnknown(data['email']!, _emailMeta),
      );
    }
    if (data.containsKey('expires_at')) {
      context.handle(
        _expiresAtMeta,
        expiresAt.isAcceptableOrUnknown(data['expires_at']!, _expiresAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SyncSession map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncSession(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      serverUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}server_url'],
      )!,
      token: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}token'],
      ),
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      ),
      email: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}email'],
      ),
      expiresAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}expires_at'],
      ),
    );
  }

  @override
  $SyncSessionsTable createAlias(String alias) {
    return $SyncSessionsTable(attachedDatabase, alias);
  }
}

class SyncSession extends DataClass implements Insertable<SyncSession> {
  final int id;
  final String serverUrl;
  final String? token;
  final String? userId;
  final String? email;
  final int? expiresAt;
  const SyncSession({
    required this.id,
    required this.serverUrl,
    this.token,
    this.userId,
    this.email,
    this.expiresAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['server_url'] = Variable<String>(serverUrl);
    if (!nullToAbsent || token != null) {
      map['token'] = Variable<String>(token);
    }
    if (!nullToAbsent || userId != null) {
      map['user_id'] = Variable<String>(userId);
    }
    if (!nullToAbsent || email != null) {
      map['email'] = Variable<String>(email);
    }
    if (!nullToAbsent || expiresAt != null) {
      map['expires_at'] = Variable<int>(expiresAt);
    }
    return map;
  }

  SyncSessionsCompanion toCompanion(bool nullToAbsent) {
    return SyncSessionsCompanion(
      id: Value(id),
      serverUrl: Value(serverUrl),
      token: token == null && nullToAbsent
          ? const Value.absent()
          : Value(token),
      userId: userId == null && nullToAbsent
          ? const Value.absent()
          : Value(userId),
      email: email == null && nullToAbsent
          ? const Value.absent()
          : Value(email),
      expiresAt: expiresAt == null && nullToAbsent
          ? const Value.absent()
          : Value(expiresAt),
    );
  }

  factory SyncSession.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncSession(
      id: serializer.fromJson<int>(json['id']),
      serverUrl: serializer.fromJson<String>(json['serverUrl']),
      token: serializer.fromJson<String?>(json['token']),
      userId: serializer.fromJson<String?>(json['userId']),
      email: serializer.fromJson<String?>(json['email']),
      expiresAt: serializer.fromJson<int?>(json['expiresAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'serverUrl': serializer.toJson<String>(serverUrl),
      'token': serializer.toJson<String?>(token),
      'userId': serializer.toJson<String?>(userId),
      'email': serializer.toJson<String?>(email),
      'expiresAt': serializer.toJson<int?>(expiresAt),
    };
  }

  SyncSession copyWith({
    int? id,
    String? serverUrl,
    Value<String?> token = const Value.absent(),
    Value<String?> userId = const Value.absent(),
    Value<String?> email = const Value.absent(),
    Value<int?> expiresAt = const Value.absent(),
  }) => SyncSession(
    id: id ?? this.id,
    serverUrl: serverUrl ?? this.serverUrl,
    token: token.present ? token.value : this.token,
    userId: userId.present ? userId.value : this.userId,
    email: email.present ? email.value : this.email,
    expiresAt: expiresAt.present ? expiresAt.value : this.expiresAt,
  );
  SyncSession copyWithCompanion(SyncSessionsCompanion data) {
    return SyncSession(
      id: data.id.present ? data.id.value : this.id,
      serverUrl: data.serverUrl.present ? data.serverUrl.value : this.serverUrl,
      token: data.token.present ? data.token.value : this.token,
      userId: data.userId.present ? data.userId.value : this.userId,
      email: data.email.present ? data.email.value : this.email,
      expiresAt: data.expiresAt.present ? data.expiresAt.value : this.expiresAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncSession(')
          ..write('id: $id, ')
          ..write('serverUrl: $serverUrl, ')
          ..write('token: $token, ')
          ..write('userId: $userId, ')
          ..write('email: $email, ')
          ..write('expiresAt: $expiresAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, serverUrl, token, userId, email, expiresAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncSession &&
          other.id == this.id &&
          other.serverUrl == this.serverUrl &&
          other.token == this.token &&
          other.userId == this.userId &&
          other.email == this.email &&
          other.expiresAt == this.expiresAt);
}

class SyncSessionsCompanion extends UpdateCompanion<SyncSession> {
  final Value<int> id;
  final Value<String> serverUrl;
  final Value<String?> token;
  final Value<String?> userId;
  final Value<String?> email;
  final Value<int?> expiresAt;
  const SyncSessionsCompanion({
    this.id = const Value.absent(),
    this.serverUrl = const Value.absent(),
    this.token = const Value.absent(),
    this.userId = const Value.absent(),
    this.email = const Value.absent(),
    this.expiresAt = const Value.absent(),
  });
  SyncSessionsCompanion.insert({
    this.id = const Value.absent(),
    required String serverUrl,
    this.token = const Value.absent(),
    this.userId = const Value.absent(),
    this.email = const Value.absent(),
    this.expiresAt = const Value.absent(),
  }) : serverUrl = Value(serverUrl);
  static Insertable<SyncSession> custom({
    Expression<int>? id,
    Expression<String>? serverUrl,
    Expression<String>? token,
    Expression<String>? userId,
    Expression<String>? email,
    Expression<int>? expiresAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (serverUrl != null) 'server_url': serverUrl,
      if (token != null) 'token': token,
      if (userId != null) 'user_id': userId,
      if (email != null) 'email': email,
      if (expiresAt != null) 'expires_at': expiresAt,
    });
  }

  SyncSessionsCompanion copyWith({
    Value<int>? id,
    Value<String>? serverUrl,
    Value<String?>? token,
    Value<String?>? userId,
    Value<String?>? email,
    Value<int?>? expiresAt,
  }) {
    return SyncSessionsCompanion(
      id: id ?? this.id,
      serverUrl: serverUrl ?? this.serverUrl,
      token: token ?? this.token,
      userId: userId ?? this.userId,
      email: email ?? this.email,
      expiresAt: expiresAt ?? this.expiresAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (serverUrl.present) {
      map['server_url'] = Variable<String>(serverUrl.value);
    }
    if (token.present) {
      map['token'] = Variable<String>(token.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (email.present) {
      map['email'] = Variable<String>(email.value);
    }
    if (expiresAt.present) {
      map['expires_at'] = Variable<int>(expiresAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncSessionsCompanion(')
          ..write('id: $id, ')
          ..write('serverUrl: $serverUrl, ')
          ..write('token: $token, ')
          ..write('userId: $userId, ')
          ..write('email: $email, ')
          ..write('expiresAt: $expiresAt')
          ..write(')'))
        .toString();
  }
}

class $RepositorySnapshotRecordsTable extends RepositorySnapshotRecords
    with TableInfo<$RepositorySnapshotRecordsTable, RepositorySnapshotRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RepositorySnapshotRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _repositoryIdMeta = const VerificationMeta(
    'repositoryId',
  );
  @override
  late final GeneratedColumn<String> repositoryId = GeneratedColumn<String>(
    'repository_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _snapshotIdsFingerprintMeta =
      const VerificationMeta('snapshotIdsFingerprint');
  @override
  late final GeneratedColumn<String> snapshotIdsFingerprint =
      GeneratedColumn<String>(
        'snapshot_ids_fingerprint',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      );
  static const VerificationMeta _summariesJsonMeta = const VerificationMeta(
    'summariesJson',
  );
  @override
  late final GeneratedColumn<String> summariesJson = GeneratedColumn<String>(
    'summaries_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statsJsonMeta = const VerificationMeta(
    'statsJson',
  );
  @override
  late final GeneratedColumn<String> statsJson = GeneratedColumn<String>(
    'stats_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastFetchedAtMeta = const VerificationMeta(
    'lastFetchedAt',
  );
  @override
  late final GeneratedColumn<int> lastFetchedAt = GeneratedColumn<int>(
    'last_fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastValidatedAtMeta = const VerificationMeta(
    'lastValidatedAt',
  );
  @override
  late final GeneratedColumn<int> lastValidatedAt = GeneratedColumn<int>(
    'last_validated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    repositoryId,
    snapshotIdsFingerprint,
    summariesJson,
    statsJson,
    lastFetchedAt,
    lastValidatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'repository_snapshot_store';
  @override
  VerificationContext validateIntegrity(
    Insertable<RepositorySnapshotRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('repository_id')) {
      context.handle(
        _repositoryIdMeta,
        repositoryId.isAcceptableOrUnknown(
          data['repository_id']!,
          _repositoryIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_repositoryIdMeta);
    }
    if (data.containsKey('snapshot_ids_fingerprint')) {
      context.handle(
        _snapshotIdsFingerprintMeta,
        snapshotIdsFingerprint.isAcceptableOrUnknown(
          data['snapshot_ids_fingerprint']!,
          _snapshotIdsFingerprintMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_snapshotIdsFingerprintMeta);
    }
    if (data.containsKey('summaries_json')) {
      context.handle(
        _summariesJsonMeta,
        summariesJson.isAcceptableOrUnknown(
          data['summaries_json']!,
          _summariesJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_summariesJsonMeta);
    }
    if (data.containsKey('stats_json')) {
      context.handle(
        _statsJsonMeta,
        statsJson.isAcceptableOrUnknown(data['stats_json']!, _statsJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_statsJsonMeta);
    }
    if (data.containsKey('last_fetched_at')) {
      context.handle(
        _lastFetchedAtMeta,
        lastFetchedAt.isAcceptableOrUnknown(
          data['last_fetched_at']!,
          _lastFetchedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_lastFetchedAtMeta);
    }
    if (data.containsKey('last_validated_at')) {
      context.handle(
        _lastValidatedAtMeta,
        lastValidatedAt.isAcceptableOrUnknown(
          data['last_validated_at']!,
          _lastValidatedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_lastValidatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {repositoryId};
  @override
  RepositorySnapshotRecord map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RepositorySnapshotRecord(
      repositoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repository_id'],
      )!,
      snapshotIdsFingerprint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}snapshot_ids_fingerprint'],
      )!,
      summariesJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summaries_json'],
      )!,
      statsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}stats_json'],
      )!,
      lastFetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_fetched_at'],
      )!,
      lastValidatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_validated_at'],
      )!,
    );
  }

  @override
  $RepositorySnapshotRecordsTable createAlias(String alias) {
    return $RepositorySnapshotRecordsTable(attachedDatabase, alias);
  }
}

class RepositorySnapshotRecord extends DataClass
    implements Insertable<RepositorySnapshotRecord> {
  final String repositoryId;
  final String snapshotIdsFingerprint;
  final String summariesJson;
  final String statsJson;
  final int lastFetchedAt;
  final int lastValidatedAt;
  const RepositorySnapshotRecord({
    required this.repositoryId,
    required this.snapshotIdsFingerprint,
    required this.summariesJson,
    required this.statsJson,
    required this.lastFetchedAt,
    required this.lastValidatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['repository_id'] = Variable<String>(repositoryId);
    map['snapshot_ids_fingerprint'] = Variable<String>(snapshotIdsFingerprint);
    map['summaries_json'] = Variable<String>(summariesJson);
    map['stats_json'] = Variable<String>(statsJson);
    map['last_fetched_at'] = Variable<int>(lastFetchedAt);
    map['last_validated_at'] = Variable<int>(lastValidatedAt);
    return map;
  }

  RepositorySnapshotRecordsCompanion toCompanion(bool nullToAbsent) {
    return RepositorySnapshotRecordsCompanion(
      repositoryId: Value(repositoryId),
      snapshotIdsFingerprint: Value(snapshotIdsFingerprint),
      summariesJson: Value(summariesJson),
      statsJson: Value(statsJson),
      lastFetchedAt: Value(lastFetchedAt),
      lastValidatedAt: Value(lastValidatedAt),
    );
  }

  factory RepositorySnapshotRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RepositorySnapshotRecord(
      repositoryId: serializer.fromJson<String>(json['repositoryId']),
      snapshotIdsFingerprint: serializer.fromJson<String>(
        json['snapshotIdsFingerprint'],
      ),
      summariesJson: serializer.fromJson<String>(json['summariesJson']),
      statsJson: serializer.fromJson<String>(json['statsJson']),
      lastFetchedAt: serializer.fromJson<int>(json['lastFetchedAt']),
      lastValidatedAt: serializer.fromJson<int>(json['lastValidatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'repositoryId': serializer.toJson<String>(repositoryId),
      'snapshotIdsFingerprint': serializer.toJson<String>(
        snapshotIdsFingerprint,
      ),
      'summariesJson': serializer.toJson<String>(summariesJson),
      'statsJson': serializer.toJson<String>(statsJson),
      'lastFetchedAt': serializer.toJson<int>(lastFetchedAt),
      'lastValidatedAt': serializer.toJson<int>(lastValidatedAt),
    };
  }

  RepositorySnapshotRecord copyWith({
    String? repositoryId,
    String? snapshotIdsFingerprint,
    String? summariesJson,
    String? statsJson,
    int? lastFetchedAt,
    int? lastValidatedAt,
  }) => RepositorySnapshotRecord(
    repositoryId: repositoryId ?? this.repositoryId,
    snapshotIdsFingerprint:
        snapshotIdsFingerprint ?? this.snapshotIdsFingerprint,
    summariesJson: summariesJson ?? this.summariesJson,
    statsJson: statsJson ?? this.statsJson,
    lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
    lastValidatedAt: lastValidatedAt ?? this.lastValidatedAt,
  );
  RepositorySnapshotRecord copyWithCompanion(
    RepositorySnapshotRecordsCompanion data,
  ) {
    return RepositorySnapshotRecord(
      repositoryId: data.repositoryId.present
          ? data.repositoryId.value
          : this.repositoryId,
      snapshotIdsFingerprint: data.snapshotIdsFingerprint.present
          ? data.snapshotIdsFingerprint.value
          : this.snapshotIdsFingerprint,
      summariesJson: data.summariesJson.present
          ? data.summariesJson.value
          : this.summariesJson,
      statsJson: data.statsJson.present ? data.statsJson.value : this.statsJson,
      lastFetchedAt: data.lastFetchedAt.present
          ? data.lastFetchedAt.value
          : this.lastFetchedAt,
      lastValidatedAt: data.lastValidatedAt.present
          ? data.lastValidatedAt.value
          : this.lastValidatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RepositorySnapshotRecord(')
          ..write('repositoryId: $repositoryId, ')
          ..write('snapshotIdsFingerprint: $snapshotIdsFingerprint, ')
          ..write('summariesJson: $summariesJson, ')
          ..write('statsJson: $statsJson, ')
          ..write('lastFetchedAt: $lastFetchedAt, ')
          ..write('lastValidatedAt: $lastValidatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    repositoryId,
    snapshotIdsFingerprint,
    summariesJson,
    statsJson,
    lastFetchedAt,
    lastValidatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RepositorySnapshotRecord &&
          other.repositoryId == this.repositoryId &&
          other.snapshotIdsFingerprint == this.snapshotIdsFingerprint &&
          other.summariesJson == this.summariesJson &&
          other.statsJson == this.statsJson &&
          other.lastFetchedAt == this.lastFetchedAt &&
          other.lastValidatedAt == this.lastValidatedAt);
}

class RepositorySnapshotRecordsCompanion
    extends UpdateCompanion<RepositorySnapshotRecord> {
  final Value<String> repositoryId;
  final Value<String> snapshotIdsFingerprint;
  final Value<String> summariesJson;
  final Value<String> statsJson;
  final Value<int> lastFetchedAt;
  final Value<int> lastValidatedAt;
  final Value<int> rowid;
  const RepositorySnapshotRecordsCompanion({
    this.repositoryId = const Value.absent(),
    this.snapshotIdsFingerprint = const Value.absent(),
    this.summariesJson = const Value.absent(),
    this.statsJson = const Value.absent(),
    this.lastFetchedAt = const Value.absent(),
    this.lastValidatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RepositorySnapshotRecordsCompanion.insert({
    required String repositoryId,
    required String snapshotIdsFingerprint,
    required String summariesJson,
    required String statsJson,
    required int lastFetchedAt,
    required int lastValidatedAt,
    this.rowid = const Value.absent(),
  }) : repositoryId = Value(repositoryId),
       snapshotIdsFingerprint = Value(snapshotIdsFingerprint),
       summariesJson = Value(summariesJson),
       statsJson = Value(statsJson),
       lastFetchedAt = Value(lastFetchedAt),
       lastValidatedAt = Value(lastValidatedAt);
  static Insertable<RepositorySnapshotRecord> custom({
    Expression<String>? repositoryId,
    Expression<String>? snapshotIdsFingerprint,
    Expression<String>? summariesJson,
    Expression<String>? statsJson,
    Expression<int>? lastFetchedAt,
    Expression<int>? lastValidatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (repositoryId != null) 'repository_id': repositoryId,
      if (snapshotIdsFingerprint != null)
        'snapshot_ids_fingerprint': snapshotIdsFingerprint,
      if (summariesJson != null) 'summaries_json': summariesJson,
      if (statsJson != null) 'stats_json': statsJson,
      if (lastFetchedAt != null) 'last_fetched_at': lastFetchedAt,
      if (lastValidatedAt != null) 'last_validated_at': lastValidatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RepositorySnapshotRecordsCompanion copyWith({
    Value<String>? repositoryId,
    Value<String>? snapshotIdsFingerprint,
    Value<String>? summariesJson,
    Value<String>? statsJson,
    Value<int>? lastFetchedAt,
    Value<int>? lastValidatedAt,
    Value<int>? rowid,
  }) {
    return RepositorySnapshotRecordsCompanion(
      repositoryId: repositoryId ?? this.repositoryId,
      snapshotIdsFingerprint:
          snapshotIdsFingerprint ?? this.snapshotIdsFingerprint,
      summariesJson: summariesJson ?? this.summariesJson,
      statsJson: statsJson ?? this.statsJson,
      lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
      lastValidatedAt: lastValidatedAt ?? this.lastValidatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (repositoryId.present) {
      map['repository_id'] = Variable<String>(repositoryId.value);
    }
    if (snapshotIdsFingerprint.present) {
      map['snapshot_ids_fingerprint'] = Variable<String>(
        snapshotIdsFingerprint.value,
      );
    }
    if (summariesJson.present) {
      map['summaries_json'] = Variable<String>(summariesJson.value);
    }
    if (statsJson.present) {
      map['stats_json'] = Variable<String>(statsJson.value);
    }
    if (lastFetchedAt.present) {
      map['last_fetched_at'] = Variable<int>(lastFetchedAt.value);
    }
    if (lastValidatedAt.present) {
      map['last_validated_at'] = Variable<int>(lastValidatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RepositorySnapshotRecordsCompanion(')
          ..write('repositoryId: $repositoryId, ')
          ..write('snapshotIdsFingerprint: $snapshotIdsFingerprint, ')
          ..write('summariesJson: $summariesJson, ')
          ..write('statsJson: $statsJson, ')
          ..write('lastFetchedAt: $lastFetchedAt, ')
          ..write('lastValidatedAt: $lastValidatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SnapshotDirectoryRecordsTable extends SnapshotDirectoryRecords
    with TableInfo<$SnapshotDirectoryRecordsTable, SnapshotDirectoryRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SnapshotDirectoryRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _repositoryIdMeta = const VerificationMeta(
    'repositoryId',
  );
  @override
  late final GeneratedColumn<String> repositoryId = GeneratedColumn<String>(
    'repository_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _snapshotIdMeta = const VerificationMeta(
    'snapshotId',
  );
  @override
  late final GeneratedColumn<String> snapshotId = GeneratedColumn<String>(
    'snapshot_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pathMeta = const VerificationMeta('path');
  @override
  late final GeneratedColumn<String> path = GeneratedColumn<String>(
    'path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _treeIdMeta = const VerificationMeta('treeId');
  @override
  late final GeneratedColumn<String> treeId = GeneratedColumn<String>(
    'tree_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _entriesJsonMeta = const VerificationMeta(
    'entriesJson',
  );
  @override
  late final GeneratedColumn<String> entriesJson = GeneratedColumn<String>(
    'entries_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastFetchedAtMeta = const VerificationMeta(
    'lastFetchedAt',
  );
  @override
  late final GeneratedColumn<int> lastFetchedAt = GeneratedColumn<int>(
    'last_fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    repositoryId,
    snapshotId,
    path,
    treeId,
    entriesJson,
    lastFetchedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'snapshot_directory_store';
  @override
  VerificationContext validateIntegrity(
    Insertable<SnapshotDirectoryRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('repository_id')) {
      context.handle(
        _repositoryIdMeta,
        repositoryId.isAcceptableOrUnknown(
          data['repository_id']!,
          _repositoryIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_repositoryIdMeta);
    }
    if (data.containsKey('snapshot_id')) {
      context.handle(
        _snapshotIdMeta,
        snapshotId.isAcceptableOrUnknown(data['snapshot_id']!, _snapshotIdMeta),
      );
    } else if (isInserting) {
      context.missing(_snapshotIdMeta);
    }
    if (data.containsKey('path')) {
      context.handle(
        _pathMeta,
        path.isAcceptableOrUnknown(data['path']!, _pathMeta),
      );
    } else if (isInserting) {
      context.missing(_pathMeta);
    }
    if (data.containsKey('tree_id')) {
      context.handle(
        _treeIdMeta,
        treeId.isAcceptableOrUnknown(data['tree_id']!, _treeIdMeta),
      );
    }
    if (data.containsKey('entries_json')) {
      context.handle(
        _entriesJsonMeta,
        entriesJson.isAcceptableOrUnknown(
          data['entries_json']!,
          _entriesJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_entriesJsonMeta);
    }
    if (data.containsKey('last_fetched_at')) {
      context.handle(
        _lastFetchedAtMeta,
        lastFetchedAt.isAcceptableOrUnknown(
          data['last_fetched_at']!,
          _lastFetchedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_lastFetchedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {repositoryId, snapshotId, path};
  @override
  SnapshotDirectoryRecord map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SnapshotDirectoryRecord(
      repositoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repository_id'],
      )!,
      snapshotId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}snapshot_id'],
      )!,
      path: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}path'],
      )!,
      treeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tree_id'],
      ),
      entriesJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entries_json'],
      )!,
      lastFetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_fetched_at'],
      )!,
    );
  }

  @override
  $SnapshotDirectoryRecordsTable createAlias(String alias) {
    return $SnapshotDirectoryRecordsTable(attachedDatabase, alias);
  }
}

class SnapshotDirectoryRecord extends DataClass
    implements Insertable<SnapshotDirectoryRecord> {
  final String repositoryId;
  final String snapshotId;
  final String path;
  final String? treeId;
  final String entriesJson;
  final int lastFetchedAt;
  const SnapshotDirectoryRecord({
    required this.repositoryId,
    required this.snapshotId,
    required this.path,
    this.treeId,
    required this.entriesJson,
    required this.lastFetchedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['repository_id'] = Variable<String>(repositoryId);
    map['snapshot_id'] = Variable<String>(snapshotId);
    map['path'] = Variable<String>(path);
    if (!nullToAbsent || treeId != null) {
      map['tree_id'] = Variable<String>(treeId);
    }
    map['entries_json'] = Variable<String>(entriesJson);
    map['last_fetched_at'] = Variable<int>(lastFetchedAt);
    return map;
  }

  SnapshotDirectoryRecordsCompanion toCompanion(bool nullToAbsent) {
    return SnapshotDirectoryRecordsCompanion(
      repositoryId: Value(repositoryId),
      snapshotId: Value(snapshotId),
      path: Value(path),
      treeId: treeId == null && nullToAbsent
          ? const Value.absent()
          : Value(treeId),
      entriesJson: Value(entriesJson),
      lastFetchedAt: Value(lastFetchedAt),
    );
  }

  factory SnapshotDirectoryRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SnapshotDirectoryRecord(
      repositoryId: serializer.fromJson<String>(json['repositoryId']),
      snapshotId: serializer.fromJson<String>(json['snapshotId']),
      path: serializer.fromJson<String>(json['path']),
      treeId: serializer.fromJson<String?>(json['treeId']),
      entriesJson: serializer.fromJson<String>(json['entriesJson']),
      lastFetchedAt: serializer.fromJson<int>(json['lastFetchedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'repositoryId': serializer.toJson<String>(repositoryId),
      'snapshotId': serializer.toJson<String>(snapshotId),
      'path': serializer.toJson<String>(path),
      'treeId': serializer.toJson<String?>(treeId),
      'entriesJson': serializer.toJson<String>(entriesJson),
      'lastFetchedAt': serializer.toJson<int>(lastFetchedAt),
    };
  }

  SnapshotDirectoryRecord copyWith({
    String? repositoryId,
    String? snapshotId,
    String? path,
    Value<String?> treeId = const Value.absent(),
    String? entriesJson,
    int? lastFetchedAt,
  }) => SnapshotDirectoryRecord(
    repositoryId: repositoryId ?? this.repositoryId,
    snapshotId: snapshotId ?? this.snapshotId,
    path: path ?? this.path,
    treeId: treeId.present ? treeId.value : this.treeId,
    entriesJson: entriesJson ?? this.entriesJson,
    lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
  );
  SnapshotDirectoryRecord copyWithCompanion(
    SnapshotDirectoryRecordsCompanion data,
  ) {
    return SnapshotDirectoryRecord(
      repositoryId: data.repositoryId.present
          ? data.repositoryId.value
          : this.repositoryId,
      snapshotId: data.snapshotId.present
          ? data.snapshotId.value
          : this.snapshotId,
      path: data.path.present ? data.path.value : this.path,
      treeId: data.treeId.present ? data.treeId.value : this.treeId,
      entriesJson: data.entriesJson.present
          ? data.entriesJson.value
          : this.entriesJson,
      lastFetchedAt: data.lastFetchedAt.present
          ? data.lastFetchedAt.value
          : this.lastFetchedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SnapshotDirectoryRecord(')
          ..write('repositoryId: $repositoryId, ')
          ..write('snapshotId: $snapshotId, ')
          ..write('path: $path, ')
          ..write('treeId: $treeId, ')
          ..write('entriesJson: $entriesJson, ')
          ..write('lastFetchedAt: $lastFetchedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    repositoryId,
    snapshotId,
    path,
    treeId,
    entriesJson,
    lastFetchedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SnapshotDirectoryRecord &&
          other.repositoryId == this.repositoryId &&
          other.snapshotId == this.snapshotId &&
          other.path == this.path &&
          other.treeId == this.treeId &&
          other.entriesJson == this.entriesJson &&
          other.lastFetchedAt == this.lastFetchedAt);
}

class SnapshotDirectoryRecordsCompanion
    extends UpdateCompanion<SnapshotDirectoryRecord> {
  final Value<String> repositoryId;
  final Value<String> snapshotId;
  final Value<String> path;
  final Value<String?> treeId;
  final Value<String> entriesJson;
  final Value<int> lastFetchedAt;
  final Value<int> rowid;
  const SnapshotDirectoryRecordsCompanion({
    this.repositoryId = const Value.absent(),
    this.snapshotId = const Value.absent(),
    this.path = const Value.absent(),
    this.treeId = const Value.absent(),
    this.entriesJson = const Value.absent(),
    this.lastFetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SnapshotDirectoryRecordsCompanion.insert({
    required String repositoryId,
    required String snapshotId,
    required String path,
    this.treeId = const Value.absent(),
    required String entriesJson,
    required int lastFetchedAt,
    this.rowid = const Value.absent(),
  }) : repositoryId = Value(repositoryId),
       snapshotId = Value(snapshotId),
       path = Value(path),
       entriesJson = Value(entriesJson),
       lastFetchedAt = Value(lastFetchedAt);
  static Insertable<SnapshotDirectoryRecord> custom({
    Expression<String>? repositoryId,
    Expression<String>? snapshotId,
    Expression<String>? path,
    Expression<String>? treeId,
    Expression<String>? entriesJson,
    Expression<int>? lastFetchedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (repositoryId != null) 'repository_id': repositoryId,
      if (snapshotId != null) 'snapshot_id': snapshotId,
      if (path != null) 'path': path,
      if (treeId != null) 'tree_id': treeId,
      if (entriesJson != null) 'entries_json': entriesJson,
      if (lastFetchedAt != null) 'last_fetched_at': lastFetchedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SnapshotDirectoryRecordsCompanion copyWith({
    Value<String>? repositoryId,
    Value<String>? snapshotId,
    Value<String>? path,
    Value<String?>? treeId,
    Value<String>? entriesJson,
    Value<int>? lastFetchedAt,
    Value<int>? rowid,
  }) {
    return SnapshotDirectoryRecordsCompanion(
      repositoryId: repositoryId ?? this.repositoryId,
      snapshotId: snapshotId ?? this.snapshotId,
      path: path ?? this.path,
      treeId: treeId ?? this.treeId,
      entriesJson: entriesJson ?? this.entriesJson,
      lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (repositoryId.present) {
      map['repository_id'] = Variable<String>(repositoryId.value);
    }
    if (snapshotId.present) {
      map['snapshot_id'] = Variable<String>(snapshotId.value);
    }
    if (path.present) {
      map['path'] = Variable<String>(path.value);
    }
    if (treeId.present) {
      map['tree_id'] = Variable<String>(treeId.value);
    }
    if (entriesJson.present) {
      map['entries_json'] = Variable<String>(entriesJson.value);
    }
    if (lastFetchedAt.present) {
      map['last_fetched_at'] = Variable<int>(lastFetchedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SnapshotDirectoryRecordsCompanion(')
          ..write('repositoryId: $repositoryId, ')
          ..write('snapshotId: $snapshotId, ')
          ..write('path: $path, ')
          ..write('treeId: $treeId, ')
          ..write('entriesJson: $entriesJson, ')
          ..write('lastFetchedAt: $lastFetchedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SnapshotDirectoryTreesTable extends SnapshotDirectoryTrees
    with TableInfo<$SnapshotDirectoryTreesTable, SnapshotDirectoryTree> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SnapshotDirectoryTreesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _repositoryIdMeta = const VerificationMeta(
    'repositoryId',
  );
  @override
  late final GeneratedColumn<String> repositoryId = GeneratedColumn<String>(
    'repository_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _treeIdMeta = const VerificationMeta('treeId');
  @override
  late final GeneratedColumn<String> treeId = GeneratedColumn<String>(
    'tree_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entriesJsonMeta = const VerificationMeta(
    'entriesJson',
  );
  @override
  late final GeneratedColumn<String> entriesJson = GeneratedColumn<String>(
    'entries_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastFetchedAtMeta = const VerificationMeta(
    'lastFetchedAt',
  );
  @override
  late final GeneratedColumn<int> lastFetchedAt = GeneratedColumn<int>(
    'last_fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    repositoryId,
    treeId,
    entriesJson,
    lastFetchedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'snapshot_directory_tree_store';
  @override
  VerificationContext validateIntegrity(
    Insertable<SnapshotDirectoryTree> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('repository_id')) {
      context.handle(
        _repositoryIdMeta,
        repositoryId.isAcceptableOrUnknown(
          data['repository_id']!,
          _repositoryIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_repositoryIdMeta);
    }
    if (data.containsKey('tree_id')) {
      context.handle(
        _treeIdMeta,
        treeId.isAcceptableOrUnknown(data['tree_id']!, _treeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_treeIdMeta);
    }
    if (data.containsKey('entries_json')) {
      context.handle(
        _entriesJsonMeta,
        entriesJson.isAcceptableOrUnknown(
          data['entries_json']!,
          _entriesJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_entriesJsonMeta);
    }
    if (data.containsKey('last_fetched_at')) {
      context.handle(
        _lastFetchedAtMeta,
        lastFetchedAt.isAcceptableOrUnknown(
          data['last_fetched_at']!,
          _lastFetchedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_lastFetchedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {repositoryId, treeId};
  @override
  SnapshotDirectoryTree map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SnapshotDirectoryTree(
      repositoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repository_id'],
      )!,
      treeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tree_id'],
      )!,
      entriesJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entries_json'],
      )!,
      lastFetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_fetched_at'],
      )!,
    );
  }

  @override
  $SnapshotDirectoryTreesTable createAlias(String alias) {
    return $SnapshotDirectoryTreesTable(attachedDatabase, alias);
  }
}

class SnapshotDirectoryTree extends DataClass
    implements Insertable<SnapshotDirectoryTree> {
  final String repositoryId;
  final String treeId;
  final String entriesJson;
  final int lastFetchedAt;
  const SnapshotDirectoryTree({
    required this.repositoryId,
    required this.treeId,
    required this.entriesJson,
    required this.lastFetchedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['repository_id'] = Variable<String>(repositoryId);
    map['tree_id'] = Variable<String>(treeId);
    map['entries_json'] = Variable<String>(entriesJson);
    map['last_fetched_at'] = Variable<int>(lastFetchedAt);
    return map;
  }

  SnapshotDirectoryTreesCompanion toCompanion(bool nullToAbsent) {
    return SnapshotDirectoryTreesCompanion(
      repositoryId: Value(repositoryId),
      treeId: Value(treeId),
      entriesJson: Value(entriesJson),
      lastFetchedAt: Value(lastFetchedAt),
    );
  }

  factory SnapshotDirectoryTree.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SnapshotDirectoryTree(
      repositoryId: serializer.fromJson<String>(json['repositoryId']),
      treeId: serializer.fromJson<String>(json['treeId']),
      entriesJson: serializer.fromJson<String>(json['entriesJson']),
      lastFetchedAt: serializer.fromJson<int>(json['lastFetchedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'repositoryId': serializer.toJson<String>(repositoryId),
      'treeId': serializer.toJson<String>(treeId),
      'entriesJson': serializer.toJson<String>(entriesJson),
      'lastFetchedAt': serializer.toJson<int>(lastFetchedAt),
    };
  }

  SnapshotDirectoryTree copyWith({
    String? repositoryId,
    String? treeId,
    String? entriesJson,
    int? lastFetchedAt,
  }) => SnapshotDirectoryTree(
    repositoryId: repositoryId ?? this.repositoryId,
    treeId: treeId ?? this.treeId,
    entriesJson: entriesJson ?? this.entriesJson,
    lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
  );
  SnapshotDirectoryTree copyWithCompanion(
    SnapshotDirectoryTreesCompanion data,
  ) {
    return SnapshotDirectoryTree(
      repositoryId: data.repositoryId.present
          ? data.repositoryId.value
          : this.repositoryId,
      treeId: data.treeId.present ? data.treeId.value : this.treeId,
      entriesJson: data.entriesJson.present
          ? data.entriesJson.value
          : this.entriesJson,
      lastFetchedAt: data.lastFetchedAt.present
          ? data.lastFetchedAt.value
          : this.lastFetchedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SnapshotDirectoryTree(')
          ..write('repositoryId: $repositoryId, ')
          ..write('treeId: $treeId, ')
          ..write('entriesJson: $entriesJson, ')
          ..write('lastFetchedAt: $lastFetchedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(repositoryId, treeId, entriesJson, lastFetchedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SnapshotDirectoryTree &&
          other.repositoryId == this.repositoryId &&
          other.treeId == this.treeId &&
          other.entriesJson == this.entriesJson &&
          other.lastFetchedAt == this.lastFetchedAt);
}

class SnapshotDirectoryTreesCompanion
    extends UpdateCompanion<SnapshotDirectoryTree> {
  final Value<String> repositoryId;
  final Value<String> treeId;
  final Value<String> entriesJson;
  final Value<int> lastFetchedAt;
  final Value<int> rowid;
  const SnapshotDirectoryTreesCompanion({
    this.repositoryId = const Value.absent(),
    this.treeId = const Value.absent(),
    this.entriesJson = const Value.absent(),
    this.lastFetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SnapshotDirectoryTreesCompanion.insert({
    required String repositoryId,
    required String treeId,
    required String entriesJson,
    required int lastFetchedAt,
    this.rowid = const Value.absent(),
  }) : repositoryId = Value(repositoryId),
       treeId = Value(treeId),
       entriesJson = Value(entriesJson),
       lastFetchedAt = Value(lastFetchedAt);
  static Insertable<SnapshotDirectoryTree> custom({
    Expression<String>? repositoryId,
    Expression<String>? treeId,
    Expression<String>? entriesJson,
    Expression<int>? lastFetchedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (repositoryId != null) 'repository_id': repositoryId,
      if (treeId != null) 'tree_id': treeId,
      if (entriesJson != null) 'entries_json': entriesJson,
      if (lastFetchedAt != null) 'last_fetched_at': lastFetchedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SnapshotDirectoryTreesCompanion copyWith({
    Value<String>? repositoryId,
    Value<String>? treeId,
    Value<String>? entriesJson,
    Value<int>? lastFetchedAt,
    Value<int>? rowid,
  }) {
    return SnapshotDirectoryTreesCompanion(
      repositoryId: repositoryId ?? this.repositoryId,
      treeId: treeId ?? this.treeId,
      entriesJson: entriesJson ?? this.entriesJson,
      lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (repositoryId.present) {
      map['repository_id'] = Variable<String>(repositoryId.value);
    }
    if (treeId.present) {
      map['tree_id'] = Variable<String>(treeId.value);
    }
    if (entriesJson.present) {
      map['entries_json'] = Variable<String>(entriesJson.value);
    }
    if (lastFetchedAt.present) {
      map['last_fetched_at'] = Variable<int>(lastFetchedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SnapshotDirectoryTreesCompanion(')
          ..write('repositoryId: $repositoryId, ')
          ..write('treeId: $treeId, ')
          ..write('entriesJson: $entriesJson, ')
          ..write('lastFetchedAt: $lastFetchedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RepositoryStatsRecordsTable extends RepositoryStatsRecords
    with TableInfo<$RepositoryStatsRecordsTable, RepositoryStatsRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RepositoryStatsRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _repositoryIdMeta = const VerificationMeta(
    'repositoryId',
  );
  @override
  late final GeneratedColumn<String> repositoryId = GeneratedColumn<String>(
    'repository_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _totalSizeBytesMeta = const VerificationMeta(
    'totalSizeBytes',
  );
  @override
  late final GeneratedColumn<int> totalSizeBytes = GeneratedColumn<int>(
    'total_size_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _totalFileCountMeta = const VerificationMeta(
    'totalFileCount',
  );
  @override
  late final GeneratedColumn<int> totalFileCount = GeneratedColumn<int>(
    'total_file_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _totalBlobCountMeta = const VerificationMeta(
    'totalBlobCount',
  );
  @override
  late final GeneratedColumn<int> totalBlobCount = GeneratedColumn<int>(
    'total_blob_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _snapshotsCountMeta = const VerificationMeta(
    'snapshotsCount',
  );
  @override
  late final GeneratedColumn<int> snapshotsCount = GeneratedColumn<int>(
    'snapshots_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _totalUncompressedSizeBytesMeta =
      const VerificationMeta('totalUncompressedSizeBytes');
  @override
  late final GeneratedColumn<int> totalUncompressedSizeBytes =
      GeneratedColumn<int>(
        'total_uncompressed_size_bytes',
        aliasedName,
        false,
        type: DriftSqlType.int,
        requiredDuringInsert: false,
        defaultValue: const Constant(0),
      );
  static const VerificationMeta _compressionSpaceSavingMeta =
      const VerificationMeta('compressionSpaceSaving');
  @override
  late final GeneratedColumn<double> compressionSpaceSaving =
      GeneratedColumn<double>(
        'compression_space_saving',
        aliasedName,
        false,
        type: DriftSqlType.double,
        requiredDuringInsert: false,
        defaultValue: const Constant(0.0),
      );
  static const VerificationMeta _compressionRatioMeta = const VerificationMeta(
    'compressionRatio',
  );
  @override
  late final GeneratedColumn<double> compressionRatio = GeneratedColumn<double>(
    'compression_ratio',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0.0),
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta(
    'fetchedAt',
  );
  @override
  late final GeneratedColumn<int> fetchedAt = GeneratedColumn<int>(
    'fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    repositoryId,
    totalSizeBytes,
    totalFileCount,
    totalBlobCount,
    snapshotsCount,
    totalUncompressedSizeBytes,
    compressionSpaceSaving,
    compressionRatio,
    fetchedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'repository_stats_store';
  @override
  VerificationContext validateIntegrity(
    Insertable<RepositoryStatsRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('repository_id')) {
      context.handle(
        _repositoryIdMeta,
        repositoryId.isAcceptableOrUnknown(
          data['repository_id']!,
          _repositoryIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_repositoryIdMeta);
    }
    if (data.containsKey('total_size_bytes')) {
      context.handle(
        _totalSizeBytesMeta,
        totalSizeBytes.isAcceptableOrUnknown(
          data['total_size_bytes']!,
          _totalSizeBytesMeta,
        ),
      );
    }
    if (data.containsKey('total_file_count')) {
      context.handle(
        _totalFileCountMeta,
        totalFileCount.isAcceptableOrUnknown(
          data['total_file_count']!,
          _totalFileCountMeta,
        ),
      );
    }
    if (data.containsKey('total_blob_count')) {
      context.handle(
        _totalBlobCountMeta,
        totalBlobCount.isAcceptableOrUnknown(
          data['total_blob_count']!,
          _totalBlobCountMeta,
        ),
      );
    }
    if (data.containsKey('snapshots_count')) {
      context.handle(
        _snapshotsCountMeta,
        snapshotsCount.isAcceptableOrUnknown(
          data['snapshots_count']!,
          _snapshotsCountMeta,
        ),
      );
    }
    if (data.containsKey('total_uncompressed_size_bytes')) {
      context.handle(
        _totalUncompressedSizeBytesMeta,
        totalUncompressedSizeBytes.isAcceptableOrUnknown(
          data['total_uncompressed_size_bytes']!,
          _totalUncompressedSizeBytesMeta,
        ),
      );
    }
    if (data.containsKey('compression_space_saving')) {
      context.handle(
        _compressionSpaceSavingMeta,
        compressionSpaceSaving.isAcceptableOrUnknown(
          data['compression_space_saving']!,
          _compressionSpaceSavingMeta,
        ),
      );
    }
    if (data.containsKey('compression_ratio')) {
      context.handle(
        _compressionRatioMeta,
        compressionRatio.isAcceptableOrUnknown(
          data['compression_ratio']!,
          _compressionRatioMeta,
        ),
      );
    }
    if (data.containsKey('fetched_at')) {
      context.handle(
        _fetchedAtMeta,
        fetchedAt.isAcceptableOrUnknown(data['fetched_at']!, _fetchedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_fetchedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {repositoryId};
  @override
  RepositoryStatsRecord map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RepositoryStatsRecord(
      repositoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repository_id'],
      )!,
      totalSizeBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}total_size_bytes'],
      )!,
      totalFileCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}total_file_count'],
      )!,
      totalBlobCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}total_blob_count'],
      )!,
      snapshotsCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}snapshots_count'],
      )!,
      totalUncompressedSizeBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}total_uncompressed_size_bytes'],
      )!,
      compressionSpaceSaving: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}compression_space_saving'],
      )!,
      compressionRatio: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}compression_ratio'],
      )!,
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}fetched_at'],
      )!,
    );
  }

  @override
  $RepositoryStatsRecordsTable createAlias(String alias) {
    return $RepositoryStatsRecordsTable(attachedDatabase, alias);
  }
}

class RepositoryStatsRecord extends DataClass
    implements Insertable<RepositoryStatsRecord> {
  final String repositoryId;
  final int totalSizeBytes;
  final int totalFileCount;
  final int totalBlobCount;
  final int snapshotsCount;
  final int totalUncompressedSizeBytes;
  final double compressionSpaceSaving;
  final double compressionRatio;
  final int fetchedAt;
  const RepositoryStatsRecord({
    required this.repositoryId,
    required this.totalSizeBytes,
    required this.totalFileCount,
    required this.totalBlobCount,
    required this.snapshotsCount,
    required this.totalUncompressedSizeBytes,
    required this.compressionSpaceSaving,
    required this.compressionRatio,
    required this.fetchedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['repository_id'] = Variable<String>(repositoryId);
    map['total_size_bytes'] = Variable<int>(totalSizeBytes);
    map['total_file_count'] = Variable<int>(totalFileCount);
    map['total_blob_count'] = Variable<int>(totalBlobCount);
    map['snapshots_count'] = Variable<int>(snapshotsCount);
    map['total_uncompressed_size_bytes'] = Variable<int>(
      totalUncompressedSizeBytes,
    );
    map['compression_space_saving'] = Variable<double>(compressionSpaceSaving);
    map['compression_ratio'] = Variable<double>(compressionRatio);
    map['fetched_at'] = Variable<int>(fetchedAt);
    return map;
  }

  RepositoryStatsRecordsCompanion toCompanion(bool nullToAbsent) {
    return RepositoryStatsRecordsCompanion(
      repositoryId: Value(repositoryId),
      totalSizeBytes: Value(totalSizeBytes),
      totalFileCount: Value(totalFileCount),
      totalBlobCount: Value(totalBlobCount),
      snapshotsCount: Value(snapshotsCount),
      totalUncompressedSizeBytes: Value(totalUncompressedSizeBytes),
      compressionSpaceSaving: Value(compressionSpaceSaving),
      compressionRatio: Value(compressionRatio),
      fetchedAt: Value(fetchedAt),
    );
  }

  factory RepositoryStatsRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RepositoryStatsRecord(
      repositoryId: serializer.fromJson<String>(json['repositoryId']),
      totalSizeBytes: serializer.fromJson<int>(json['totalSizeBytes']),
      totalFileCount: serializer.fromJson<int>(json['totalFileCount']),
      totalBlobCount: serializer.fromJson<int>(json['totalBlobCount']),
      snapshotsCount: serializer.fromJson<int>(json['snapshotsCount']),
      totalUncompressedSizeBytes: serializer.fromJson<int>(
        json['totalUncompressedSizeBytes'],
      ),
      compressionSpaceSaving: serializer.fromJson<double>(
        json['compressionSpaceSaving'],
      ),
      compressionRatio: serializer.fromJson<double>(json['compressionRatio']),
      fetchedAt: serializer.fromJson<int>(json['fetchedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'repositoryId': serializer.toJson<String>(repositoryId),
      'totalSizeBytes': serializer.toJson<int>(totalSizeBytes),
      'totalFileCount': serializer.toJson<int>(totalFileCount),
      'totalBlobCount': serializer.toJson<int>(totalBlobCount),
      'snapshotsCount': serializer.toJson<int>(snapshotsCount),
      'totalUncompressedSizeBytes': serializer.toJson<int>(
        totalUncompressedSizeBytes,
      ),
      'compressionSpaceSaving': serializer.toJson<double>(
        compressionSpaceSaving,
      ),
      'compressionRatio': serializer.toJson<double>(compressionRatio),
      'fetchedAt': serializer.toJson<int>(fetchedAt),
    };
  }

  RepositoryStatsRecord copyWith({
    String? repositoryId,
    int? totalSizeBytes,
    int? totalFileCount,
    int? totalBlobCount,
    int? snapshotsCount,
    int? totalUncompressedSizeBytes,
    double? compressionSpaceSaving,
    double? compressionRatio,
    int? fetchedAt,
  }) => RepositoryStatsRecord(
    repositoryId: repositoryId ?? this.repositoryId,
    totalSizeBytes: totalSizeBytes ?? this.totalSizeBytes,
    totalFileCount: totalFileCount ?? this.totalFileCount,
    totalBlobCount: totalBlobCount ?? this.totalBlobCount,
    snapshotsCount: snapshotsCount ?? this.snapshotsCount,
    totalUncompressedSizeBytes:
        totalUncompressedSizeBytes ?? this.totalUncompressedSizeBytes,
    compressionSpaceSaving:
        compressionSpaceSaving ?? this.compressionSpaceSaving,
    compressionRatio: compressionRatio ?? this.compressionRatio,
    fetchedAt: fetchedAt ?? this.fetchedAt,
  );
  RepositoryStatsRecord copyWithCompanion(
    RepositoryStatsRecordsCompanion data,
  ) {
    return RepositoryStatsRecord(
      repositoryId: data.repositoryId.present
          ? data.repositoryId.value
          : this.repositoryId,
      totalSizeBytes: data.totalSizeBytes.present
          ? data.totalSizeBytes.value
          : this.totalSizeBytes,
      totalFileCount: data.totalFileCount.present
          ? data.totalFileCount.value
          : this.totalFileCount,
      totalBlobCount: data.totalBlobCount.present
          ? data.totalBlobCount.value
          : this.totalBlobCount,
      snapshotsCount: data.snapshotsCount.present
          ? data.snapshotsCount.value
          : this.snapshotsCount,
      totalUncompressedSizeBytes: data.totalUncompressedSizeBytes.present
          ? data.totalUncompressedSizeBytes.value
          : this.totalUncompressedSizeBytes,
      compressionSpaceSaving: data.compressionSpaceSaving.present
          ? data.compressionSpaceSaving.value
          : this.compressionSpaceSaving,
      compressionRatio: data.compressionRatio.present
          ? data.compressionRatio.value
          : this.compressionRatio,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RepositoryStatsRecord(')
          ..write('repositoryId: $repositoryId, ')
          ..write('totalSizeBytes: $totalSizeBytes, ')
          ..write('totalFileCount: $totalFileCount, ')
          ..write('totalBlobCount: $totalBlobCount, ')
          ..write('snapshotsCount: $snapshotsCount, ')
          ..write('totalUncompressedSizeBytes: $totalUncompressedSizeBytes, ')
          ..write('compressionSpaceSaving: $compressionSpaceSaving, ')
          ..write('compressionRatio: $compressionRatio, ')
          ..write('fetchedAt: $fetchedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    repositoryId,
    totalSizeBytes,
    totalFileCount,
    totalBlobCount,
    snapshotsCount,
    totalUncompressedSizeBytes,
    compressionSpaceSaving,
    compressionRatio,
    fetchedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RepositoryStatsRecord &&
          other.repositoryId == this.repositoryId &&
          other.totalSizeBytes == this.totalSizeBytes &&
          other.totalFileCount == this.totalFileCount &&
          other.totalBlobCount == this.totalBlobCount &&
          other.snapshotsCount == this.snapshotsCount &&
          other.totalUncompressedSizeBytes == this.totalUncompressedSizeBytes &&
          other.compressionSpaceSaving == this.compressionSpaceSaving &&
          other.compressionRatio == this.compressionRatio &&
          other.fetchedAt == this.fetchedAt);
}

class RepositoryStatsRecordsCompanion
    extends UpdateCompanion<RepositoryStatsRecord> {
  final Value<String> repositoryId;
  final Value<int> totalSizeBytes;
  final Value<int> totalFileCount;
  final Value<int> totalBlobCount;
  final Value<int> snapshotsCount;
  final Value<int> totalUncompressedSizeBytes;
  final Value<double> compressionSpaceSaving;
  final Value<double> compressionRatio;
  final Value<int> fetchedAt;
  final Value<int> rowid;
  const RepositoryStatsRecordsCompanion({
    this.repositoryId = const Value.absent(),
    this.totalSizeBytes = const Value.absent(),
    this.totalFileCount = const Value.absent(),
    this.totalBlobCount = const Value.absent(),
    this.snapshotsCount = const Value.absent(),
    this.totalUncompressedSizeBytes = const Value.absent(),
    this.compressionSpaceSaving = const Value.absent(),
    this.compressionRatio = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RepositoryStatsRecordsCompanion.insert({
    required String repositoryId,
    this.totalSizeBytes = const Value.absent(),
    this.totalFileCount = const Value.absent(),
    this.totalBlobCount = const Value.absent(),
    this.snapshotsCount = const Value.absent(),
    this.totalUncompressedSizeBytes = const Value.absent(),
    this.compressionSpaceSaving = const Value.absent(),
    this.compressionRatio = const Value.absent(),
    required int fetchedAt,
    this.rowid = const Value.absent(),
  }) : repositoryId = Value(repositoryId),
       fetchedAt = Value(fetchedAt);
  static Insertable<RepositoryStatsRecord> custom({
    Expression<String>? repositoryId,
    Expression<int>? totalSizeBytes,
    Expression<int>? totalFileCount,
    Expression<int>? totalBlobCount,
    Expression<int>? snapshotsCount,
    Expression<int>? totalUncompressedSizeBytes,
    Expression<double>? compressionSpaceSaving,
    Expression<double>? compressionRatio,
    Expression<int>? fetchedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (repositoryId != null) 'repository_id': repositoryId,
      if (totalSizeBytes != null) 'total_size_bytes': totalSizeBytes,
      if (totalFileCount != null) 'total_file_count': totalFileCount,
      if (totalBlobCount != null) 'total_blob_count': totalBlobCount,
      if (snapshotsCount != null) 'snapshots_count': snapshotsCount,
      if (totalUncompressedSizeBytes != null)
        'total_uncompressed_size_bytes': totalUncompressedSizeBytes,
      if (compressionSpaceSaving != null)
        'compression_space_saving': compressionSpaceSaving,
      if (compressionRatio != null) 'compression_ratio': compressionRatio,
      if (fetchedAt != null) 'fetched_at': fetchedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RepositoryStatsRecordsCompanion copyWith({
    Value<String>? repositoryId,
    Value<int>? totalSizeBytes,
    Value<int>? totalFileCount,
    Value<int>? totalBlobCount,
    Value<int>? snapshotsCount,
    Value<int>? totalUncompressedSizeBytes,
    Value<double>? compressionSpaceSaving,
    Value<double>? compressionRatio,
    Value<int>? fetchedAt,
    Value<int>? rowid,
  }) {
    return RepositoryStatsRecordsCompanion(
      repositoryId: repositoryId ?? this.repositoryId,
      totalSizeBytes: totalSizeBytes ?? this.totalSizeBytes,
      totalFileCount: totalFileCount ?? this.totalFileCount,
      totalBlobCount: totalBlobCount ?? this.totalBlobCount,
      snapshotsCount: snapshotsCount ?? this.snapshotsCount,
      totalUncompressedSizeBytes:
          totalUncompressedSizeBytes ?? this.totalUncompressedSizeBytes,
      compressionSpaceSaving:
          compressionSpaceSaving ?? this.compressionSpaceSaving,
      compressionRatio: compressionRatio ?? this.compressionRatio,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (repositoryId.present) {
      map['repository_id'] = Variable<String>(repositoryId.value);
    }
    if (totalSizeBytes.present) {
      map['total_size_bytes'] = Variable<int>(totalSizeBytes.value);
    }
    if (totalFileCount.present) {
      map['total_file_count'] = Variable<int>(totalFileCount.value);
    }
    if (totalBlobCount.present) {
      map['total_blob_count'] = Variable<int>(totalBlobCount.value);
    }
    if (snapshotsCount.present) {
      map['snapshots_count'] = Variable<int>(snapshotsCount.value);
    }
    if (totalUncompressedSizeBytes.present) {
      map['total_uncompressed_size_bytes'] = Variable<int>(
        totalUncompressedSizeBytes.value,
      );
    }
    if (compressionSpaceSaving.present) {
      map['compression_space_saving'] = Variable<double>(
        compressionSpaceSaving.value,
      );
    }
    if (compressionRatio.present) {
      map['compression_ratio'] = Variable<double>(compressionRatio.value);
    }
    if (fetchedAt.present) {
      map['fetched_at'] = Variable<int>(fetchedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RepositoryStatsRecordsCompanion(')
          ..write('repositoryId: $repositoryId, ')
          ..write('totalSizeBytes: $totalSizeBytes, ')
          ..write('totalFileCount: $totalFileCount, ')
          ..write('totalBlobCount: $totalBlobCount, ')
          ..write('snapshotsCount: $snapshotsCount, ')
          ..write('totalUncompressedSizeBytes: $totalUncompressedSizeBytes, ')
          ..write('compressionSpaceSaving: $compressionSpaceSaving, ')
          ..write('compressionRatio: $compressionRatio, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncJobsTable extends SyncJobs with TableInfo<$SyncJobsTable, SyncJob> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncJobsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _repositoryIdMeta = const VerificationMeta(
    'repositoryId',
  );
  @override
  late final GeneratedColumn<String> repositoryId = GeneratedColumn<String>(
    'repository_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _syncModeMeta = const VerificationMeta(
    'syncMode',
  );
  @override
  late final GeneratedColumn<String> syncMode = GeneratedColumn<String>(
    'sync_mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('backup'),
  );
  static const VerificationMeta _triggerTypeMeta = const VerificationMeta(
    'triggerType',
  );
  @override
  late final GeneratedColumn<String> triggerType = GeneratedColumn<String>(
    'trigger_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('onChange'),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('queued'),
  );
  static const VerificationMeta _progressMeta = const VerificationMeta(
    'progress',
  );
  @override
  late final GeneratedColumn<double> progress = GeneratedColumn<double>(
    'progress',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _filesCheckedMeta = const VerificationMeta(
    'filesChecked',
  );
  @override
  late final GeneratedColumn<int> filesChecked = GeneratedColumn<int>(
    'files_checked',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _filesChangedMeta = const VerificationMeta(
    'filesChanged',
  );
  @override
  late final GeneratedColumn<int> filesChanged = GeneratedColumn<int>(
    'files_changed',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _bytesTransferredMeta = const VerificationMeta(
    'bytesTransferred',
  );
  @override
  late final GeneratedColumn<int> bytesTransferred = GeneratedColumn<int>(
    'bytes_transferred',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _snapshotIdMeta = const VerificationMeta(
    'snapshotId',
  );
  @override
  late final GeneratedColumn<String> snapshotId = GeneratedColumn<String>(
    'snapshot_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _errorMessageMeta = const VerificationMeta(
    'errorMessage',
  );
  @override
  late final GeneratedColumn<String> errorMessage = GeneratedColumn<String>(
    'error_message',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _retryCountMeta = const VerificationMeta(
    'retryCount',
  );
  @override
  late final GeneratedColumn<int> retryCount = GeneratedColumn<int>(
    'retry_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta(
    'startedAt',
  );
  @override
  late final GeneratedColumn<int> startedAt = GeneratedColumn<int>(
    'started_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _finishedAtMeta = const VerificationMeta(
    'finishedAt',
  );
  @override
  late final GeneratedColumn<int> finishedAt = GeneratedColumn<int>(
    'finished_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _skippedJsonMeta = const VerificationMeta(
    'skippedJson',
  );
  @override
  late final GeneratedColumn<String> skippedJson = GeneratedColumn<String>(
    'skipped_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    repositoryId,
    syncMode,
    triggerType,
    status,
    progress,
    filesChecked,
    filesChanged,
    bytesTransferred,
    snapshotId,
    errorMessage,
    retryCount,
    startedAt,
    finishedAt,
    createdAt,
    skippedJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_jobs';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncJob> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('repository_id')) {
      context.handle(
        _repositoryIdMeta,
        repositoryId.isAcceptableOrUnknown(
          data['repository_id']!,
          _repositoryIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_repositoryIdMeta);
    }
    if (data.containsKey('sync_mode')) {
      context.handle(
        _syncModeMeta,
        syncMode.isAcceptableOrUnknown(data['sync_mode']!, _syncModeMeta),
      );
    }
    if (data.containsKey('trigger_type')) {
      context.handle(
        _triggerTypeMeta,
        triggerType.isAcceptableOrUnknown(
          data['trigger_type']!,
          _triggerTypeMeta,
        ),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('progress')) {
      context.handle(
        _progressMeta,
        progress.isAcceptableOrUnknown(data['progress']!, _progressMeta),
      );
    }
    if (data.containsKey('files_checked')) {
      context.handle(
        _filesCheckedMeta,
        filesChecked.isAcceptableOrUnknown(
          data['files_checked']!,
          _filesCheckedMeta,
        ),
      );
    }
    if (data.containsKey('files_changed')) {
      context.handle(
        _filesChangedMeta,
        filesChanged.isAcceptableOrUnknown(
          data['files_changed']!,
          _filesChangedMeta,
        ),
      );
    }
    if (data.containsKey('bytes_transferred')) {
      context.handle(
        _bytesTransferredMeta,
        bytesTransferred.isAcceptableOrUnknown(
          data['bytes_transferred']!,
          _bytesTransferredMeta,
        ),
      );
    }
    if (data.containsKey('snapshot_id')) {
      context.handle(
        _snapshotIdMeta,
        snapshotId.isAcceptableOrUnknown(data['snapshot_id']!, _snapshotIdMeta),
      );
    }
    if (data.containsKey('error_message')) {
      context.handle(
        _errorMessageMeta,
        errorMessage.isAcceptableOrUnknown(
          data['error_message']!,
          _errorMessageMeta,
        ),
      );
    }
    if (data.containsKey('retry_count')) {
      context.handle(
        _retryCountMeta,
        retryCount.isAcceptableOrUnknown(data['retry_count']!, _retryCountMeta),
      );
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    }
    if (data.containsKey('finished_at')) {
      context.handle(
        _finishedAtMeta,
        finishedAt.isAcceptableOrUnknown(data['finished_at']!, _finishedAtMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('skipped_json')) {
      context.handle(
        _skippedJsonMeta,
        skippedJson.isAcceptableOrUnknown(
          data['skipped_json']!,
          _skippedJsonMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SyncJob map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncJob(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      repositoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repository_id'],
      )!,
      syncMode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sync_mode'],
      )!,
      triggerType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trigger_type'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      progress: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}progress'],
      )!,
      filesChecked: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}files_checked'],
      )!,
      filesChanged: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}files_changed'],
      )!,
      bytesTransferred: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bytes_transferred'],
      )!,
      snapshotId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}snapshot_id'],
      ),
      errorMessage: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error_message'],
      ),
      retryCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}retry_count'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}started_at'],
      ),
      finishedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}finished_at'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      skippedJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}skipped_json'],
      ),
    );
  }

  @override
  $SyncJobsTable createAlias(String alias) {
    return $SyncJobsTable(attachedDatabase, alias);
  }
}

class SyncJob extends DataClass implements Insertable<SyncJob> {
  final String id;
  final String repositoryId;
  final String syncMode;
  final String triggerType;
  final String status;
  final double progress;
  final int filesChecked;
  final int filesChanged;
  final int bytesTransferred;
  final String? snapshotId;
  final String? errorMessage;
  final int retryCount;
  final int? startedAt;
  final int? finishedAt;
  final int createdAt;
  final String? skippedJson;
  const SyncJob({
    required this.id,
    required this.repositoryId,
    required this.syncMode,
    required this.triggerType,
    required this.status,
    required this.progress,
    required this.filesChecked,
    required this.filesChanged,
    required this.bytesTransferred,
    this.snapshotId,
    this.errorMessage,
    required this.retryCount,
    this.startedAt,
    this.finishedAt,
    required this.createdAt,
    this.skippedJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['repository_id'] = Variable<String>(repositoryId);
    map['sync_mode'] = Variable<String>(syncMode);
    map['trigger_type'] = Variable<String>(triggerType);
    map['status'] = Variable<String>(status);
    map['progress'] = Variable<double>(progress);
    map['files_checked'] = Variable<int>(filesChecked);
    map['files_changed'] = Variable<int>(filesChanged);
    map['bytes_transferred'] = Variable<int>(bytesTransferred);
    if (!nullToAbsent || snapshotId != null) {
      map['snapshot_id'] = Variable<String>(snapshotId);
    }
    if (!nullToAbsent || errorMessage != null) {
      map['error_message'] = Variable<String>(errorMessage);
    }
    map['retry_count'] = Variable<int>(retryCount);
    if (!nullToAbsent || startedAt != null) {
      map['started_at'] = Variable<int>(startedAt);
    }
    if (!nullToAbsent || finishedAt != null) {
      map['finished_at'] = Variable<int>(finishedAt);
    }
    map['created_at'] = Variable<int>(createdAt);
    if (!nullToAbsent || skippedJson != null) {
      map['skipped_json'] = Variable<String>(skippedJson);
    }
    return map;
  }

  SyncJobsCompanion toCompanion(bool nullToAbsent) {
    return SyncJobsCompanion(
      id: Value(id),
      repositoryId: Value(repositoryId),
      syncMode: Value(syncMode),
      triggerType: Value(triggerType),
      status: Value(status),
      progress: Value(progress),
      filesChecked: Value(filesChecked),
      filesChanged: Value(filesChanged),
      bytesTransferred: Value(bytesTransferred),
      snapshotId: snapshotId == null && nullToAbsent
          ? const Value.absent()
          : Value(snapshotId),
      errorMessage: errorMessage == null && nullToAbsent
          ? const Value.absent()
          : Value(errorMessage),
      retryCount: Value(retryCount),
      startedAt: startedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(startedAt),
      finishedAt: finishedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(finishedAt),
      createdAt: Value(createdAt),
      skippedJson: skippedJson == null && nullToAbsent
          ? const Value.absent()
          : Value(skippedJson),
    );
  }

  factory SyncJob.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncJob(
      id: serializer.fromJson<String>(json['id']),
      repositoryId: serializer.fromJson<String>(json['repositoryId']),
      syncMode: serializer.fromJson<String>(json['syncMode']),
      triggerType: serializer.fromJson<String>(json['triggerType']),
      status: serializer.fromJson<String>(json['status']),
      progress: serializer.fromJson<double>(json['progress']),
      filesChecked: serializer.fromJson<int>(json['filesChecked']),
      filesChanged: serializer.fromJson<int>(json['filesChanged']),
      bytesTransferred: serializer.fromJson<int>(json['bytesTransferred']),
      snapshotId: serializer.fromJson<String?>(json['snapshotId']),
      errorMessage: serializer.fromJson<String?>(json['errorMessage']),
      retryCount: serializer.fromJson<int>(json['retryCount']),
      startedAt: serializer.fromJson<int?>(json['startedAt']),
      finishedAt: serializer.fromJson<int?>(json['finishedAt']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      skippedJson: serializer.fromJson<String?>(json['skippedJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'repositoryId': serializer.toJson<String>(repositoryId),
      'syncMode': serializer.toJson<String>(syncMode),
      'triggerType': serializer.toJson<String>(triggerType),
      'status': serializer.toJson<String>(status),
      'progress': serializer.toJson<double>(progress),
      'filesChecked': serializer.toJson<int>(filesChecked),
      'filesChanged': serializer.toJson<int>(filesChanged),
      'bytesTransferred': serializer.toJson<int>(bytesTransferred),
      'snapshotId': serializer.toJson<String?>(snapshotId),
      'errorMessage': serializer.toJson<String?>(errorMessage),
      'retryCount': serializer.toJson<int>(retryCount),
      'startedAt': serializer.toJson<int?>(startedAt),
      'finishedAt': serializer.toJson<int?>(finishedAt),
      'createdAt': serializer.toJson<int>(createdAt),
      'skippedJson': serializer.toJson<String?>(skippedJson),
    };
  }

  SyncJob copyWith({
    String? id,
    String? repositoryId,
    String? syncMode,
    String? triggerType,
    String? status,
    double? progress,
    int? filesChecked,
    int? filesChanged,
    int? bytesTransferred,
    Value<String?> snapshotId = const Value.absent(),
    Value<String?> errorMessage = const Value.absent(),
    int? retryCount,
    Value<int?> startedAt = const Value.absent(),
    Value<int?> finishedAt = const Value.absent(),
    int? createdAt,
    Value<String?> skippedJson = const Value.absent(),
  }) => SyncJob(
    id: id ?? this.id,
    repositoryId: repositoryId ?? this.repositoryId,
    syncMode: syncMode ?? this.syncMode,
    triggerType: triggerType ?? this.triggerType,
    status: status ?? this.status,
    progress: progress ?? this.progress,
    filesChecked: filesChecked ?? this.filesChecked,
    filesChanged: filesChanged ?? this.filesChanged,
    bytesTransferred: bytesTransferred ?? this.bytesTransferred,
    snapshotId: snapshotId.present ? snapshotId.value : this.snapshotId,
    errorMessage: errorMessage.present ? errorMessage.value : this.errorMessage,
    retryCount: retryCount ?? this.retryCount,
    startedAt: startedAt.present ? startedAt.value : this.startedAt,
    finishedAt: finishedAt.present ? finishedAt.value : this.finishedAt,
    createdAt: createdAt ?? this.createdAt,
    skippedJson: skippedJson.present ? skippedJson.value : this.skippedJson,
  );
  SyncJob copyWithCompanion(SyncJobsCompanion data) {
    return SyncJob(
      id: data.id.present ? data.id.value : this.id,
      repositoryId: data.repositoryId.present
          ? data.repositoryId.value
          : this.repositoryId,
      syncMode: data.syncMode.present ? data.syncMode.value : this.syncMode,
      triggerType: data.triggerType.present
          ? data.triggerType.value
          : this.triggerType,
      status: data.status.present ? data.status.value : this.status,
      progress: data.progress.present ? data.progress.value : this.progress,
      filesChecked: data.filesChecked.present
          ? data.filesChecked.value
          : this.filesChecked,
      filesChanged: data.filesChanged.present
          ? data.filesChanged.value
          : this.filesChanged,
      bytesTransferred: data.bytesTransferred.present
          ? data.bytesTransferred.value
          : this.bytesTransferred,
      snapshotId: data.snapshotId.present
          ? data.snapshotId.value
          : this.snapshotId,
      errorMessage: data.errorMessage.present
          ? data.errorMessage.value
          : this.errorMessage,
      retryCount: data.retryCount.present
          ? data.retryCount.value
          : this.retryCount,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      finishedAt: data.finishedAt.present
          ? data.finishedAt.value
          : this.finishedAt,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      skippedJson: data.skippedJson.present
          ? data.skippedJson.value
          : this.skippedJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncJob(')
          ..write('id: $id, ')
          ..write('repositoryId: $repositoryId, ')
          ..write('syncMode: $syncMode, ')
          ..write('triggerType: $triggerType, ')
          ..write('status: $status, ')
          ..write('progress: $progress, ')
          ..write('filesChecked: $filesChecked, ')
          ..write('filesChanged: $filesChanged, ')
          ..write('bytesTransferred: $bytesTransferred, ')
          ..write('snapshotId: $snapshotId, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('retryCount: $retryCount, ')
          ..write('startedAt: $startedAt, ')
          ..write('finishedAt: $finishedAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('skippedJson: $skippedJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    repositoryId,
    syncMode,
    triggerType,
    status,
    progress,
    filesChecked,
    filesChanged,
    bytesTransferred,
    snapshotId,
    errorMessage,
    retryCount,
    startedAt,
    finishedAt,
    createdAt,
    skippedJson,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncJob &&
          other.id == this.id &&
          other.repositoryId == this.repositoryId &&
          other.syncMode == this.syncMode &&
          other.triggerType == this.triggerType &&
          other.status == this.status &&
          other.progress == this.progress &&
          other.filesChecked == this.filesChecked &&
          other.filesChanged == this.filesChanged &&
          other.bytesTransferred == this.bytesTransferred &&
          other.snapshotId == this.snapshotId &&
          other.errorMessage == this.errorMessage &&
          other.retryCount == this.retryCount &&
          other.startedAt == this.startedAt &&
          other.finishedAt == this.finishedAt &&
          other.createdAt == this.createdAt &&
          other.skippedJson == this.skippedJson);
}

class SyncJobsCompanion extends UpdateCompanion<SyncJob> {
  final Value<String> id;
  final Value<String> repositoryId;
  final Value<String> syncMode;
  final Value<String> triggerType;
  final Value<String> status;
  final Value<double> progress;
  final Value<int> filesChecked;
  final Value<int> filesChanged;
  final Value<int> bytesTransferred;
  final Value<String?> snapshotId;
  final Value<String?> errorMessage;
  final Value<int> retryCount;
  final Value<int?> startedAt;
  final Value<int?> finishedAt;
  final Value<int> createdAt;
  final Value<String?> skippedJson;
  final Value<int> rowid;
  const SyncJobsCompanion({
    this.id = const Value.absent(),
    this.repositoryId = const Value.absent(),
    this.syncMode = const Value.absent(),
    this.triggerType = const Value.absent(),
    this.status = const Value.absent(),
    this.progress = const Value.absent(),
    this.filesChecked = const Value.absent(),
    this.filesChanged = const Value.absent(),
    this.bytesTransferred = const Value.absent(),
    this.snapshotId = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.retryCount = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.finishedAt = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.skippedJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncJobsCompanion.insert({
    required String id,
    required String repositoryId,
    this.syncMode = const Value.absent(),
    this.triggerType = const Value.absent(),
    this.status = const Value.absent(),
    this.progress = const Value.absent(),
    this.filesChecked = const Value.absent(),
    this.filesChanged = const Value.absent(),
    this.bytesTransferred = const Value.absent(),
    this.snapshotId = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.retryCount = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.finishedAt = const Value.absent(),
    required int createdAt,
    this.skippedJson = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       repositoryId = Value(repositoryId),
       createdAt = Value(createdAt);
  static Insertable<SyncJob> custom({
    Expression<String>? id,
    Expression<String>? repositoryId,
    Expression<String>? syncMode,
    Expression<String>? triggerType,
    Expression<String>? status,
    Expression<double>? progress,
    Expression<int>? filesChecked,
    Expression<int>? filesChanged,
    Expression<int>? bytesTransferred,
    Expression<String>? snapshotId,
    Expression<String>? errorMessage,
    Expression<int>? retryCount,
    Expression<int>? startedAt,
    Expression<int>? finishedAt,
    Expression<int>? createdAt,
    Expression<String>? skippedJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (repositoryId != null) 'repository_id': repositoryId,
      if (syncMode != null) 'sync_mode': syncMode,
      if (triggerType != null) 'trigger_type': triggerType,
      if (status != null) 'status': status,
      if (progress != null) 'progress': progress,
      if (filesChecked != null) 'files_checked': filesChecked,
      if (filesChanged != null) 'files_changed': filesChanged,
      if (bytesTransferred != null) 'bytes_transferred': bytesTransferred,
      if (snapshotId != null) 'snapshot_id': snapshotId,
      if (errorMessage != null) 'error_message': errorMessage,
      if (retryCount != null) 'retry_count': retryCount,
      if (startedAt != null) 'started_at': startedAt,
      if (finishedAt != null) 'finished_at': finishedAt,
      if (createdAt != null) 'created_at': createdAt,
      if (skippedJson != null) 'skipped_json': skippedJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncJobsCompanion copyWith({
    Value<String>? id,
    Value<String>? repositoryId,
    Value<String>? syncMode,
    Value<String>? triggerType,
    Value<String>? status,
    Value<double>? progress,
    Value<int>? filesChecked,
    Value<int>? filesChanged,
    Value<int>? bytesTransferred,
    Value<String?>? snapshotId,
    Value<String?>? errorMessage,
    Value<int>? retryCount,
    Value<int?>? startedAt,
    Value<int?>? finishedAt,
    Value<int>? createdAt,
    Value<String?>? skippedJson,
    Value<int>? rowid,
  }) {
    return SyncJobsCompanion(
      id: id ?? this.id,
      repositoryId: repositoryId ?? this.repositoryId,
      syncMode: syncMode ?? this.syncMode,
      triggerType: triggerType ?? this.triggerType,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      filesChecked: filesChecked ?? this.filesChecked,
      filesChanged: filesChanged ?? this.filesChanged,
      bytesTransferred: bytesTransferred ?? this.bytesTransferred,
      snapshotId: snapshotId ?? this.snapshotId,
      errorMessage: errorMessage ?? this.errorMessage,
      retryCount: retryCount ?? this.retryCount,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      createdAt: createdAt ?? this.createdAt,
      skippedJson: skippedJson ?? this.skippedJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (repositoryId.present) {
      map['repository_id'] = Variable<String>(repositoryId.value);
    }
    if (syncMode.present) {
      map['sync_mode'] = Variable<String>(syncMode.value);
    }
    if (triggerType.present) {
      map['trigger_type'] = Variable<String>(triggerType.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (progress.present) {
      map['progress'] = Variable<double>(progress.value);
    }
    if (filesChecked.present) {
      map['files_checked'] = Variable<int>(filesChecked.value);
    }
    if (filesChanged.present) {
      map['files_changed'] = Variable<int>(filesChanged.value);
    }
    if (bytesTransferred.present) {
      map['bytes_transferred'] = Variable<int>(bytesTransferred.value);
    }
    if (snapshotId.present) {
      map['snapshot_id'] = Variable<String>(snapshotId.value);
    }
    if (errorMessage.present) {
      map['error_message'] = Variable<String>(errorMessage.value);
    }
    if (retryCount.present) {
      map['retry_count'] = Variable<int>(retryCount.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<int>(startedAt.value);
    }
    if (finishedAt.present) {
      map['finished_at'] = Variable<int>(finishedAt.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (skippedJson.present) {
      map['skipped_json'] = Variable<String>(skippedJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncJobsCompanion(')
          ..write('id: $id, ')
          ..write('repositoryId: $repositoryId, ')
          ..write('syncMode: $syncMode, ')
          ..write('triggerType: $triggerType, ')
          ..write('status: $status, ')
          ..write('progress: $progress, ')
          ..write('filesChecked: $filesChecked, ')
          ..write('filesChanged: $filesChanged, ')
          ..write('bytesTransferred: $bytesTransferred, ')
          ..write('snapshotId: $snapshotId, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('retryCount: $retryCount, ')
          ..write('startedAt: $startedAt, ')
          ..write('finishedAt: $finishedAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('skippedJson: $skippedJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ConnectionsTable extends Connections
    with TableInfo<$ConnectionsTable, Connection> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ConnectionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _providerMeta = const VerificationMeta(
    'provider',
  );
  @override
  late final GeneratedColumn<String> provider = GeneratedColumn<String>(
    'provider',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta(
    'displayName',
  );
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rcloneConfigMeta = const VerificationMeta(
    'rcloneConfig',
  );
  @override
  late final GeneratedColumn<String> rcloneConfig = GeneratedColumn<String>(
    'rclone_config',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _refreshTokenMeta = const VerificationMeta(
    'refreshToken',
  );
  @override
  late final GeneratedColumn<String> refreshToken = GeneratedColumn<String>(
    'refresh_token',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _tokenExpiresAtMeta = const VerificationMeta(
    'tokenExpiresAt',
  );
  @override
  late final GeneratedColumn<int> tokenExpiresAt = GeneratedColumn<int>(
    'token_expires_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    provider,
    displayName,
    rcloneConfig,
    refreshToken,
    tokenExpiresAt,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'connections';
  @override
  VerificationContext validateIntegrity(
    Insertable<Connection> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('provider')) {
      context.handle(
        _providerMeta,
        provider.isAcceptableOrUnknown(data['provider']!, _providerMeta),
      );
    } else if (isInserting) {
      context.missing(_providerMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(
        _displayNameMeta,
        displayName.isAcceptableOrUnknown(
          data['display_name']!,
          _displayNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('rclone_config')) {
      context.handle(
        _rcloneConfigMeta,
        rcloneConfig.isAcceptableOrUnknown(
          data['rclone_config']!,
          _rcloneConfigMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_rcloneConfigMeta);
    }
    if (data.containsKey('refresh_token')) {
      context.handle(
        _refreshTokenMeta,
        refreshToken.isAcceptableOrUnknown(
          data['refresh_token']!,
          _refreshTokenMeta,
        ),
      );
    }
    if (data.containsKey('token_expires_at')) {
      context.handle(
        _tokenExpiresAtMeta,
        tokenExpiresAt.isAcceptableOrUnknown(
          data['token_expires_at']!,
          _tokenExpiresAtMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Connection map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Connection(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      provider: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}provider'],
      )!,
      displayName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}display_name'],
      )!,
      rcloneConfig: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rclone_config'],
      )!,
      refreshToken: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}refresh_token'],
      ),
      tokenExpiresAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}token_expires_at'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $ConnectionsTable createAlias(String alias) {
    return $ConnectionsTable(attachedDatabase, alias);
  }
}

class Connection extends DataClass implements Insertable<Connection> {
  final String id;
  final String provider;
  final String displayName;
  final String rcloneConfig;
  final String? refreshToken;
  final int? tokenExpiresAt;
  final int createdAt;
  final int updatedAt;
  const Connection({
    required this.id,
    required this.provider,
    required this.displayName,
    required this.rcloneConfig,
    this.refreshToken,
    this.tokenExpiresAt,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['provider'] = Variable<String>(provider);
    map['display_name'] = Variable<String>(displayName);
    map['rclone_config'] = Variable<String>(rcloneConfig);
    if (!nullToAbsent || refreshToken != null) {
      map['refresh_token'] = Variable<String>(refreshToken);
    }
    if (!nullToAbsent || tokenExpiresAt != null) {
      map['token_expires_at'] = Variable<int>(tokenExpiresAt);
    }
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  ConnectionsCompanion toCompanion(bool nullToAbsent) {
    return ConnectionsCompanion(
      id: Value(id),
      provider: Value(provider),
      displayName: Value(displayName),
      rcloneConfig: Value(rcloneConfig),
      refreshToken: refreshToken == null && nullToAbsent
          ? const Value.absent()
          : Value(refreshToken),
      tokenExpiresAt: tokenExpiresAt == null && nullToAbsent
          ? const Value.absent()
          : Value(tokenExpiresAt),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory Connection.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Connection(
      id: serializer.fromJson<String>(json['id']),
      provider: serializer.fromJson<String>(json['provider']),
      displayName: serializer.fromJson<String>(json['displayName']),
      rcloneConfig: serializer.fromJson<String>(json['rcloneConfig']),
      refreshToken: serializer.fromJson<String?>(json['refreshToken']),
      tokenExpiresAt: serializer.fromJson<int?>(json['tokenExpiresAt']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'provider': serializer.toJson<String>(provider),
      'displayName': serializer.toJson<String>(displayName),
      'rcloneConfig': serializer.toJson<String>(rcloneConfig),
      'refreshToken': serializer.toJson<String?>(refreshToken),
      'tokenExpiresAt': serializer.toJson<int?>(tokenExpiresAt),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  Connection copyWith({
    String? id,
    String? provider,
    String? displayName,
    String? rcloneConfig,
    Value<String?> refreshToken = const Value.absent(),
    Value<int?> tokenExpiresAt = const Value.absent(),
    int? createdAt,
    int? updatedAt,
  }) => Connection(
    id: id ?? this.id,
    provider: provider ?? this.provider,
    displayName: displayName ?? this.displayName,
    rcloneConfig: rcloneConfig ?? this.rcloneConfig,
    refreshToken: refreshToken.present ? refreshToken.value : this.refreshToken,
    tokenExpiresAt: tokenExpiresAt.present
        ? tokenExpiresAt.value
        : this.tokenExpiresAt,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  Connection copyWithCompanion(ConnectionsCompanion data) {
    return Connection(
      id: data.id.present ? data.id.value : this.id,
      provider: data.provider.present ? data.provider.value : this.provider,
      displayName: data.displayName.present
          ? data.displayName.value
          : this.displayName,
      rcloneConfig: data.rcloneConfig.present
          ? data.rcloneConfig.value
          : this.rcloneConfig,
      refreshToken: data.refreshToken.present
          ? data.refreshToken.value
          : this.refreshToken,
      tokenExpiresAt: data.tokenExpiresAt.present
          ? data.tokenExpiresAt.value
          : this.tokenExpiresAt,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Connection(')
          ..write('id: $id, ')
          ..write('provider: $provider, ')
          ..write('displayName: $displayName, ')
          ..write('rcloneConfig: $rcloneConfig, ')
          ..write('refreshToken: $refreshToken, ')
          ..write('tokenExpiresAt: $tokenExpiresAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    provider,
    displayName,
    rcloneConfig,
    refreshToken,
    tokenExpiresAt,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Connection &&
          other.id == this.id &&
          other.provider == this.provider &&
          other.displayName == this.displayName &&
          other.rcloneConfig == this.rcloneConfig &&
          other.refreshToken == this.refreshToken &&
          other.tokenExpiresAt == this.tokenExpiresAt &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class ConnectionsCompanion extends UpdateCompanion<Connection> {
  final Value<String> id;
  final Value<String> provider;
  final Value<String> displayName;
  final Value<String> rcloneConfig;
  final Value<String?> refreshToken;
  final Value<int?> tokenExpiresAt;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const ConnectionsCompanion({
    this.id = const Value.absent(),
    this.provider = const Value.absent(),
    this.displayName = const Value.absent(),
    this.rcloneConfig = const Value.absent(),
    this.refreshToken = const Value.absent(),
    this.tokenExpiresAt = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ConnectionsCompanion.insert({
    required String id,
    required String provider,
    required String displayName,
    required String rcloneConfig,
    this.refreshToken = const Value.absent(),
    this.tokenExpiresAt = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       provider = Value(provider),
       displayName = Value(displayName),
       rcloneConfig = Value(rcloneConfig),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<Connection> custom({
    Expression<String>? id,
    Expression<String>? provider,
    Expression<String>? displayName,
    Expression<String>? rcloneConfig,
    Expression<String>? refreshToken,
    Expression<int>? tokenExpiresAt,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (provider != null) 'provider': provider,
      if (displayName != null) 'display_name': displayName,
      if (rcloneConfig != null) 'rclone_config': rcloneConfig,
      if (refreshToken != null) 'refresh_token': refreshToken,
      if (tokenExpiresAt != null) 'token_expires_at': tokenExpiresAt,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ConnectionsCompanion copyWith({
    Value<String>? id,
    Value<String>? provider,
    Value<String>? displayName,
    Value<String>? rcloneConfig,
    Value<String?>? refreshToken,
    Value<int?>? tokenExpiresAt,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return ConnectionsCompanion(
      id: id ?? this.id,
      provider: provider ?? this.provider,
      displayName: displayName ?? this.displayName,
      rcloneConfig: rcloneConfig ?? this.rcloneConfig,
      refreshToken: refreshToken ?? this.refreshToken,
      tokenExpiresAt: tokenExpiresAt ?? this.tokenExpiresAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (provider.present) {
      map['provider'] = Variable<String>(provider.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (rcloneConfig.present) {
      map['rclone_config'] = Variable<String>(rcloneConfig.value);
    }
    if (refreshToken.present) {
      map['refresh_token'] = Variable<String>(refreshToken.value);
    }
    if (tokenExpiresAt.present) {
      map['token_expires_at'] = Variable<int>(tokenExpiresAt.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ConnectionsCompanion(')
          ..write('id: $id, ')
          ..write('provider: $provider, ')
          ..write('displayName: $displayName, ')
          ..write('rcloneConfig: $rcloneConfig, ')
          ..write('refreshToken: $refreshToken, ')
          ..write('tokenExpiresAt: $tokenExpiresAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncPairsTable extends SyncPairs
    with TableInfo<$SyncPairsTable, SyncPairRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncPairsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _repositoryIdMeta = const VerificationMeta(
    'repositoryId',
  );
  @override
  late final GeneratedColumn<String> repositoryId = GeneratedColumn<String>(
    'repository_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourcesJsonMeta = const VerificationMeta(
    'sourcesJson',
  );
  @override
  late final GeneratedColumn<String> sourcesJson = GeneratedColumn<String>(
    'sources_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _destinationsJsonMeta = const VerificationMeta(
    'destinationsJson',
  );
  @override
  late final GeneratedColumn<String> destinationsJson = GeneratedColumn<String>(
    'destinations_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _modeMeta = const VerificationMeta('mode');
  @override
  late final GeneratedColumn<String> mode = GeneratedColumn<String>(
    'mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('copy'),
  );
  static const VerificationMeta _enabledMeta = const VerificationMeta(
    'enabled',
  );
  @override
  late final GeneratedColumn<bool> enabled = GeneratedColumn<bool>(
    'enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("enabled" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _includeSourceFolderMeta =
      const VerificationMeta('includeSourceFolder');
  @override
  late final GeneratedColumn<bool> includeSourceFolder = GeneratedColumn<bool>(
    'include_source_folder',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("include_source_folder" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _destinationPrefixMeta = const VerificationMeta(
    'destinationPrefix',
  );
  @override
  late final GeneratedColumn<String> destinationPrefix =
      GeneratedColumn<String>(
        'destination_prefix',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const Constant(''),
      );
  static const VerificationMeta _filtersJsonMeta = const VerificationMeta(
    'filtersJson',
  );
  @override
  late final GeneratedColumn<String> filtersJson = GeneratedColumn<String>(
    'filters_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _scheduleTypeMeta = const VerificationMeta(
    'scheduleType',
  );
  @override
  late final GeneratedColumn<String> scheduleType = GeneratedColumn<String>(
    'schedule_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('manual'),
  );
  static const VerificationMeta _intervalMinutesMeta = const VerificationMeta(
    'intervalMinutes',
  );
  @override
  late final GeneratedColumn<int> intervalMinutes = GeneratedColumn<int>(
    'interval_minutes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(30),
  );
  static const VerificationMeta _debounceSecondsMeta = const VerificationMeta(
    'debounceSeconds',
  );
  @override
  late final GeneratedColumn<int> debounceSeconds = GeneratedColumn<int>(
    'debounce_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(5),
  );
  static const VerificationMeta _conflictPolicyMeta = const VerificationMeta(
    'conflictPolicy',
  );
  @override
  late final GeneratedColumn<String> conflictPolicy = GeneratedColumn<String>(
    'conflict_policy',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('ask'),
  );
  static const VerificationMeta _conflictSuffixMeta = const VerificationMeta(
    'conflictSuffix',
  );
  @override
  late final GeneratedColumn<String> conflictSuffix = GeneratedColumn<String>(
    'conflict_suffix',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('.syncter-conflict'),
  );
  static const VerificationMeta _maxDeleteCountMeta = const VerificationMeta(
    'maxDeleteCount',
  );
  @override
  late final GeneratedColumn<int> maxDeleteCount = GeneratedColumn<int>(
    'max_delete_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(100),
  );
  static const VerificationMeta _maxDeletePercentMeta = const VerificationMeta(
    'maxDeletePercent',
  );
  @override
  late final GeneratedColumn<double> maxDeletePercent = GeneratedColumn<double>(
    'max_delete_percent',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(10.0),
  );
  static const VerificationMeta _trashEnabledMeta = const VerificationMeta(
    'trashEnabled',
  );
  @override
  late final GeneratedColumn<bool> trashEnabled = GeneratedColumn<bool>(
    'trash_enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("trash_enabled" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _trashPathMeta = const VerificationMeta(
    'trashPath',
  );
  @override
  late final GeneratedColumn<String> trashPath = GeneratedColumn<String>(
    'trash_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('_syncter-trash'),
  );
  static const VerificationMeta _trashRetentionDaysMeta =
      const VerificationMeta('trashRetentionDays');
  @override
  late final GeneratedColumn<int> trashRetentionDays = GeneratedColumn<int>(
    'trash_retention_days',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(30),
  );
  static const VerificationMeta _encryptionModeMeta = const VerificationMeta(
    'encryptionMode',
  );
  @override
  late final GeneratedColumn<String> encryptionMode = GeneratedColumn<String>(
    'encryption_mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('required'),
  );
  static const VerificationMeta _cryptKeyIdMeta = const VerificationMeta(
    'cryptKeyId',
  );
  @override
  late final GeneratedColumn<String> cryptKeyId = GeneratedColumn<String>(
    'crypt_key_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _networkConstraintMeta = const VerificationMeta(
    'networkConstraint',
  );
  @override
  late final GeneratedColumn<String> networkConstraint =
      GeneratedColumn<String>(
        'network_constraint',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const Constant('any'),
      );
  static const VerificationMeta _batteryAwareMeta = const VerificationMeta(
    'batteryAware',
  );
  @override
  late final GeneratedColumn<bool> batteryAware = GeneratedColumn<bool>(
    'battery_aware',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("battery_aware" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _chargingOnlyMeta = const VerificationMeta(
    'chargingOnly',
  );
  @override
  late final GeneratedColumn<bool> chargingOnly = GeneratedColumn<bool>(
    'charging_only',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("charging_only" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('idle'),
  );
  static const VerificationMeta _needsResyncMeta = const VerificationMeta(
    'needsResync',
  );
  @override
  late final GeneratedColumn<bool> needsResync = GeneratedColumn<bool>(
    'needs_resync',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("needs_resync" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _lastRunIdMeta = const VerificationMeta(
    'lastRunId',
  );
  @override
  late final GeneratedColumn<String> lastRunId = GeneratedColumn<String>(
    'last_run_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _excludeJsonMeta = const VerificationMeta(
    'excludeJson',
  );
  @override
  late final GeneratedColumn<String> excludeJson = GeneratedColumn<String>(
    'exclude_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    repositoryId,
    name,
    sourcesJson,
    destinationsJson,
    mode,
    enabled,
    includeSourceFolder,
    destinationPrefix,
    filtersJson,
    scheduleType,
    intervalMinutes,
    debounceSeconds,
    conflictPolicy,
    conflictSuffix,
    maxDeleteCount,
    maxDeletePercent,
    trashEnabled,
    trashPath,
    trashRetentionDays,
    encryptionMode,
    cryptKeyId,
    networkConstraint,
    batteryAware,
    chargingOnly,
    status,
    needsResync,
    lastRunId,
    createdAt,
    updatedAt,
    excludeJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_pairs';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncPairRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('repository_id')) {
      context.handle(
        _repositoryIdMeta,
        repositoryId.isAcceptableOrUnknown(
          data['repository_id']!,
          _repositoryIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_repositoryIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('sources_json')) {
      context.handle(
        _sourcesJsonMeta,
        sourcesJson.isAcceptableOrUnknown(
          data['sources_json']!,
          _sourcesJsonMeta,
        ),
      );
    }
    if (data.containsKey('destinations_json')) {
      context.handle(
        _destinationsJsonMeta,
        destinationsJson.isAcceptableOrUnknown(
          data['destinations_json']!,
          _destinationsJsonMeta,
        ),
      );
    }
    if (data.containsKey('mode')) {
      context.handle(
        _modeMeta,
        mode.isAcceptableOrUnknown(data['mode']!, _modeMeta),
      );
    }
    if (data.containsKey('enabled')) {
      context.handle(
        _enabledMeta,
        enabled.isAcceptableOrUnknown(data['enabled']!, _enabledMeta),
      );
    }
    if (data.containsKey('include_source_folder')) {
      context.handle(
        _includeSourceFolderMeta,
        includeSourceFolder.isAcceptableOrUnknown(
          data['include_source_folder']!,
          _includeSourceFolderMeta,
        ),
      );
    }
    if (data.containsKey('destination_prefix')) {
      context.handle(
        _destinationPrefixMeta,
        destinationPrefix.isAcceptableOrUnknown(
          data['destination_prefix']!,
          _destinationPrefixMeta,
        ),
      );
    }
    if (data.containsKey('filters_json')) {
      context.handle(
        _filtersJsonMeta,
        filtersJson.isAcceptableOrUnknown(
          data['filters_json']!,
          _filtersJsonMeta,
        ),
      );
    }
    if (data.containsKey('schedule_type')) {
      context.handle(
        _scheduleTypeMeta,
        scheduleType.isAcceptableOrUnknown(
          data['schedule_type']!,
          _scheduleTypeMeta,
        ),
      );
    }
    if (data.containsKey('interval_minutes')) {
      context.handle(
        _intervalMinutesMeta,
        intervalMinutes.isAcceptableOrUnknown(
          data['interval_minutes']!,
          _intervalMinutesMeta,
        ),
      );
    }
    if (data.containsKey('debounce_seconds')) {
      context.handle(
        _debounceSecondsMeta,
        debounceSeconds.isAcceptableOrUnknown(
          data['debounce_seconds']!,
          _debounceSecondsMeta,
        ),
      );
    }
    if (data.containsKey('conflict_policy')) {
      context.handle(
        _conflictPolicyMeta,
        conflictPolicy.isAcceptableOrUnknown(
          data['conflict_policy']!,
          _conflictPolicyMeta,
        ),
      );
    }
    if (data.containsKey('conflict_suffix')) {
      context.handle(
        _conflictSuffixMeta,
        conflictSuffix.isAcceptableOrUnknown(
          data['conflict_suffix']!,
          _conflictSuffixMeta,
        ),
      );
    }
    if (data.containsKey('max_delete_count')) {
      context.handle(
        _maxDeleteCountMeta,
        maxDeleteCount.isAcceptableOrUnknown(
          data['max_delete_count']!,
          _maxDeleteCountMeta,
        ),
      );
    }
    if (data.containsKey('max_delete_percent')) {
      context.handle(
        _maxDeletePercentMeta,
        maxDeletePercent.isAcceptableOrUnknown(
          data['max_delete_percent']!,
          _maxDeletePercentMeta,
        ),
      );
    }
    if (data.containsKey('trash_enabled')) {
      context.handle(
        _trashEnabledMeta,
        trashEnabled.isAcceptableOrUnknown(
          data['trash_enabled']!,
          _trashEnabledMeta,
        ),
      );
    }
    if (data.containsKey('trash_path')) {
      context.handle(
        _trashPathMeta,
        trashPath.isAcceptableOrUnknown(data['trash_path']!, _trashPathMeta),
      );
    }
    if (data.containsKey('trash_retention_days')) {
      context.handle(
        _trashRetentionDaysMeta,
        trashRetentionDays.isAcceptableOrUnknown(
          data['trash_retention_days']!,
          _trashRetentionDaysMeta,
        ),
      );
    }
    if (data.containsKey('encryption_mode')) {
      context.handle(
        _encryptionModeMeta,
        encryptionMode.isAcceptableOrUnknown(
          data['encryption_mode']!,
          _encryptionModeMeta,
        ),
      );
    }
    if (data.containsKey('crypt_key_id')) {
      context.handle(
        _cryptKeyIdMeta,
        cryptKeyId.isAcceptableOrUnknown(
          data['crypt_key_id']!,
          _cryptKeyIdMeta,
        ),
      );
    }
    if (data.containsKey('network_constraint')) {
      context.handle(
        _networkConstraintMeta,
        networkConstraint.isAcceptableOrUnknown(
          data['network_constraint']!,
          _networkConstraintMeta,
        ),
      );
    }
    if (data.containsKey('battery_aware')) {
      context.handle(
        _batteryAwareMeta,
        batteryAware.isAcceptableOrUnknown(
          data['battery_aware']!,
          _batteryAwareMeta,
        ),
      );
    }
    if (data.containsKey('charging_only')) {
      context.handle(
        _chargingOnlyMeta,
        chargingOnly.isAcceptableOrUnknown(
          data['charging_only']!,
          _chargingOnlyMeta,
        ),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('needs_resync')) {
      context.handle(
        _needsResyncMeta,
        needsResync.isAcceptableOrUnknown(
          data['needs_resync']!,
          _needsResyncMeta,
        ),
      );
    }
    if (data.containsKey('last_run_id')) {
      context.handle(
        _lastRunIdMeta,
        lastRunId.isAcceptableOrUnknown(data['last_run_id']!, _lastRunIdMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('exclude_json')) {
      context.handle(
        _excludeJsonMeta,
        excludeJson.isAcceptableOrUnknown(
          data['exclude_json']!,
          _excludeJsonMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SyncPairRecord map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncPairRecord(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      repositoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}repository_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      sourcesJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sources_json'],
      )!,
      destinationsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}destinations_json'],
      )!,
      mode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mode'],
      )!,
      enabled: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}enabled'],
      )!,
      includeSourceFolder: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}include_source_folder'],
      )!,
      destinationPrefix: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}destination_prefix'],
      )!,
      filtersJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}filters_json'],
      )!,
      scheduleType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}schedule_type'],
      )!,
      intervalMinutes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}interval_minutes'],
      )!,
      debounceSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}debounce_seconds'],
      )!,
      conflictPolicy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conflict_policy'],
      )!,
      conflictSuffix: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}conflict_suffix'],
      )!,
      maxDeleteCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}max_delete_count'],
      )!,
      maxDeletePercent: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}max_delete_percent'],
      )!,
      trashEnabled: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}trash_enabled'],
      )!,
      trashPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trash_path'],
      )!,
      trashRetentionDays: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}trash_retention_days'],
      )!,
      encryptionMode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}encryption_mode'],
      )!,
      cryptKeyId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}crypt_key_id'],
      ),
      networkConstraint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}network_constraint'],
      )!,
      batteryAware: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}battery_aware'],
      )!,
      chargingOnly: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}charging_only'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      needsResync: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}needs_resync'],
      )!,
      lastRunId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_run_id'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
      excludeJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}exclude_json'],
      )!,
    );
  }

  @override
  $SyncPairsTable createAlias(String alias) {
    return $SyncPairsTable(attachedDatabase, alias);
  }
}

class SyncPairRecord extends DataClass implements Insertable<SyncPairRecord> {
  final String id;
  final String repositoryId;
  final String name;
  final String sourcesJson;
  final String destinationsJson;
  final String mode;
  final bool enabled;
  final bool includeSourceFolder;
  final String destinationPrefix;
  final String filtersJson;
  final String scheduleType;
  final int intervalMinutes;
  final int debounceSeconds;
  final String conflictPolicy;
  final String conflictSuffix;
  final int maxDeleteCount;
  final double maxDeletePercent;
  final bool trashEnabled;
  final String trashPath;
  final int trashRetentionDays;
  final String encryptionMode;
  final String? cryptKeyId;
  final String networkConstraint;
  final bool batteryAware;
  final bool chargingOnly;
  final String status;
  final bool needsResync;
  final String? lastRunId;
  final int createdAt;
  final int updatedAt;
  final String excludeJson;
  const SyncPairRecord({
    required this.id,
    required this.repositoryId,
    required this.name,
    required this.sourcesJson,
    required this.destinationsJson,
    required this.mode,
    required this.enabled,
    required this.includeSourceFolder,
    required this.destinationPrefix,
    required this.filtersJson,
    required this.scheduleType,
    required this.intervalMinutes,
    required this.debounceSeconds,
    required this.conflictPolicy,
    required this.conflictSuffix,
    required this.maxDeleteCount,
    required this.maxDeletePercent,
    required this.trashEnabled,
    required this.trashPath,
    required this.trashRetentionDays,
    required this.encryptionMode,
    this.cryptKeyId,
    required this.networkConstraint,
    required this.batteryAware,
    required this.chargingOnly,
    required this.status,
    required this.needsResync,
    this.lastRunId,
    required this.createdAt,
    required this.updatedAt,
    required this.excludeJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['repository_id'] = Variable<String>(repositoryId);
    map['name'] = Variable<String>(name);
    map['sources_json'] = Variable<String>(sourcesJson);
    map['destinations_json'] = Variable<String>(destinationsJson);
    map['mode'] = Variable<String>(mode);
    map['enabled'] = Variable<bool>(enabled);
    map['include_source_folder'] = Variable<bool>(includeSourceFolder);
    map['destination_prefix'] = Variable<String>(destinationPrefix);
    map['filters_json'] = Variable<String>(filtersJson);
    map['schedule_type'] = Variable<String>(scheduleType);
    map['interval_minutes'] = Variable<int>(intervalMinutes);
    map['debounce_seconds'] = Variable<int>(debounceSeconds);
    map['conflict_policy'] = Variable<String>(conflictPolicy);
    map['conflict_suffix'] = Variable<String>(conflictSuffix);
    map['max_delete_count'] = Variable<int>(maxDeleteCount);
    map['max_delete_percent'] = Variable<double>(maxDeletePercent);
    map['trash_enabled'] = Variable<bool>(trashEnabled);
    map['trash_path'] = Variable<String>(trashPath);
    map['trash_retention_days'] = Variable<int>(trashRetentionDays);
    map['encryption_mode'] = Variable<String>(encryptionMode);
    if (!nullToAbsent || cryptKeyId != null) {
      map['crypt_key_id'] = Variable<String>(cryptKeyId);
    }
    map['network_constraint'] = Variable<String>(networkConstraint);
    map['battery_aware'] = Variable<bool>(batteryAware);
    map['charging_only'] = Variable<bool>(chargingOnly);
    map['status'] = Variable<String>(status);
    map['needs_resync'] = Variable<bool>(needsResync);
    if (!nullToAbsent || lastRunId != null) {
      map['last_run_id'] = Variable<String>(lastRunId);
    }
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    map['exclude_json'] = Variable<String>(excludeJson);
    return map;
  }

  SyncPairsCompanion toCompanion(bool nullToAbsent) {
    return SyncPairsCompanion(
      id: Value(id),
      repositoryId: Value(repositoryId),
      name: Value(name),
      sourcesJson: Value(sourcesJson),
      destinationsJson: Value(destinationsJson),
      mode: Value(mode),
      enabled: Value(enabled),
      includeSourceFolder: Value(includeSourceFolder),
      destinationPrefix: Value(destinationPrefix),
      filtersJson: Value(filtersJson),
      scheduleType: Value(scheduleType),
      intervalMinutes: Value(intervalMinutes),
      debounceSeconds: Value(debounceSeconds),
      conflictPolicy: Value(conflictPolicy),
      conflictSuffix: Value(conflictSuffix),
      maxDeleteCount: Value(maxDeleteCount),
      maxDeletePercent: Value(maxDeletePercent),
      trashEnabled: Value(trashEnabled),
      trashPath: Value(trashPath),
      trashRetentionDays: Value(trashRetentionDays),
      encryptionMode: Value(encryptionMode),
      cryptKeyId: cryptKeyId == null && nullToAbsent
          ? const Value.absent()
          : Value(cryptKeyId),
      networkConstraint: Value(networkConstraint),
      batteryAware: Value(batteryAware),
      chargingOnly: Value(chargingOnly),
      status: Value(status),
      needsResync: Value(needsResync),
      lastRunId: lastRunId == null && nullToAbsent
          ? const Value.absent()
          : Value(lastRunId),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
      excludeJson: Value(excludeJson),
    );
  }

  factory SyncPairRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncPairRecord(
      id: serializer.fromJson<String>(json['id']),
      repositoryId: serializer.fromJson<String>(json['repositoryId']),
      name: serializer.fromJson<String>(json['name']),
      sourcesJson: serializer.fromJson<String>(json['sourcesJson']),
      destinationsJson: serializer.fromJson<String>(json['destinationsJson']),
      mode: serializer.fromJson<String>(json['mode']),
      enabled: serializer.fromJson<bool>(json['enabled']),
      includeSourceFolder: serializer.fromJson<bool>(
        json['includeSourceFolder'],
      ),
      destinationPrefix: serializer.fromJson<String>(json['destinationPrefix']),
      filtersJson: serializer.fromJson<String>(json['filtersJson']),
      scheduleType: serializer.fromJson<String>(json['scheduleType']),
      intervalMinutes: serializer.fromJson<int>(json['intervalMinutes']),
      debounceSeconds: serializer.fromJson<int>(json['debounceSeconds']),
      conflictPolicy: serializer.fromJson<String>(json['conflictPolicy']),
      conflictSuffix: serializer.fromJson<String>(json['conflictSuffix']),
      maxDeleteCount: serializer.fromJson<int>(json['maxDeleteCount']),
      maxDeletePercent: serializer.fromJson<double>(json['maxDeletePercent']),
      trashEnabled: serializer.fromJson<bool>(json['trashEnabled']),
      trashPath: serializer.fromJson<String>(json['trashPath']),
      trashRetentionDays: serializer.fromJson<int>(json['trashRetentionDays']),
      encryptionMode: serializer.fromJson<String>(json['encryptionMode']),
      cryptKeyId: serializer.fromJson<String?>(json['cryptKeyId']),
      networkConstraint: serializer.fromJson<String>(json['networkConstraint']),
      batteryAware: serializer.fromJson<bool>(json['batteryAware']),
      chargingOnly: serializer.fromJson<bool>(json['chargingOnly']),
      status: serializer.fromJson<String>(json['status']),
      needsResync: serializer.fromJson<bool>(json['needsResync']),
      lastRunId: serializer.fromJson<String?>(json['lastRunId']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
      excludeJson: serializer.fromJson<String>(json['excludeJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'repositoryId': serializer.toJson<String>(repositoryId),
      'name': serializer.toJson<String>(name),
      'sourcesJson': serializer.toJson<String>(sourcesJson),
      'destinationsJson': serializer.toJson<String>(destinationsJson),
      'mode': serializer.toJson<String>(mode),
      'enabled': serializer.toJson<bool>(enabled),
      'includeSourceFolder': serializer.toJson<bool>(includeSourceFolder),
      'destinationPrefix': serializer.toJson<String>(destinationPrefix),
      'filtersJson': serializer.toJson<String>(filtersJson),
      'scheduleType': serializer.toJson<String>(scheduleType),
      'intervalMinutes': serializer.toJson<int>(intervalMinutes),
      'debounceSeconds': serializer.toJson<int>(debounceSeconds),
      'conflictPolicy': serializer.toJson<String>(conflictPolicy),
      'conflictSuffix': serializer.toJson<String>(conflictSuffix),
      'maxDeleteCount': serializer.toJson<int>(maxDeleteCount),
      'maxDeletePercent': serializer.toJson<double>(maxDeletePercent),
      'trashEnabled': serializer.toJson<bool>(trashEnabled),
      'trashPath': serializer.toJson<String>(trashPath),
      'trashRetentionDays': serializer.toJson<int>(trashRetentionDays),
      'encryptionMode': serializer.toJson<String>(encryptionMode),
      'cryptKeyId': serializer.toJson<String?>(cryptKeyId),
      'networkConstraint': serializer.toJson<String>(networkConstraint),
      'batteryAware': serializer.toJson<bool>(batteryAware),
      'chargingOnly': serializer.toJson<bool>(chargingOnly),
      'status': serializer.toJson<String>(status),
      'needsResync': serializer.toJson<bool>(needsResync),
      'lastRunId': serializer.toJson<String?>(lastRunId),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
      'excludeJson': serializer.toJson<String>(excludeJson),
    };
  }

  SyncPairRecord copyWith({
    String? id,
    String? repositoryId,
    String? name,
    String? sourcesJson,
    String? destinationsJson,
    String? mode,
    bool? enabled,
    bool? includeSourceFolder,
    String? destinationPrefix,
    String? filtersJson,
    String? scheduleType,
    int? intervalMinutes,
    int? debounceSeconds,
    String? conflictPolicy,
    String? conflictSuffix,
    int? maxDeleteCount,
    double? maxDeletePercent,
    bool? trashEnabled,
    String? trashPath,
    int? trashRetentionDays,
    String? encryptionMode,
    Value<String?> cryptKeyId = const Value.absent(),
    String? networkConstraint,
    bool? batteryAware,
    bool? chargingOnly,
    String? status,
    bool? needsResync,
    Value<String?> lastRunId = const Value.absent(),
    int? createdAt,
    int? updatedAt,
    String? excludeJson,
  }) => SyncPairRecord(
    id: id ?? this.id,
    repositoryId: repositoryId ?? this.repositoryId,
    name: name ?? this.name,
    sourcesJson: sourcesJson ?? this.sourcesJson,
    destinationsJson: destinationsJson ?? this.destinationsJson,
    mode: mode ?? this.mode,
    enabled: enabled ?? this.enabled,
    includeSourceFolder: includeSourceFolder ?? this.includeSourceFolder,
    destinationPrefix: destinationPrefix ?? this.destinationPrefix,
    filtersJson: filtersJson ?? this.filtersJson,
    scheduleType: scheduleType ?? this.scheduleType,
    intervalMinutes: intervalMinutes ?? this.intervalMinutes,
    debounceSeconds: debounceSeconds ?? this.debounceSeconds,
    conflictPolicy: conflictPolicy ?? this.conflictPolicy,
    conflictSuffix: conflictSuffix ?? this.conflictSuffix,
    maxDeleteCount: maxDeleteCount ?? this.maxDeleteCount,
    maxDeletePercent: maxDeletePercent ?? this.maxDeletePercent,
    trashEnabled: trashEnabled ?? this.trashEnabled,
    trashPath: trashPath ?? this.trashPath,
    trashRetentionDays: trashRetentionDays ?? this.trashRetentionDays,
    encryptionMode: encryptionMode ?? this.encryptionMode,
    cryptKeyId: cryptKeyId.present ? cryptKeyId.value : this.cryptKeyId,
    networkConstraint: networkConstraint ?? this.networkConstraint,
    batteryAware: batteryAware ?? this.batteryAware,
    chargingOnly: chargingOnly ?? this.chargingOnly,
    status: status ?? this.status,
    needsResync: needsResync ?? this.needsResync,
    lastRunId: lastRunId.present ? lastRunId.value : this.lastRunId,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    excludeJson: excludeJson ?? this.excludeJson,
  );
  SyncPairRecord copyWithCompanion(SyncPairsCompanion data) {
    return SyncPairRecord(
      id: data.id.present ? data.id.value : this.id,
      repositoryId: data.repositoryId.present
          ? data.repositoryId.value
          : this.repositoryId,
      name: data.name.present ? data.name.value : this.name,
      sourcesJson: data.sourcesJson.present
          ? data.sourcesJson.value
          : this.sourcesJson,
      destinationsJson: data.destinationsJson.present
          ? data.destinationsJson.value
          : this.destinationsJson,
      mode: data.mode.present ? data.mode.value : this.mode,
      enabled: data.enabled.present ? data.enabled.value : this.enabled,
      includeSourceFolder: data.includeSourceFolder.present
          ? data.includeSourceFolder.value
          : this.includeSourceFolder,
      destinationPrefix: data.destinationPrefix.present
          ? data.destinationPrefix.value
          : this.destinationPrefix,
      filtersJson: data.filtersJson.present
          ? data.filtersJson.value
          : this.filtersJson,
      scheduleType: data.scheduleType.present
          ? data.scheduleType.value
          : this.scheduleType,
      intervalMinutes: data.intervalMinutes.present
          ? data.intervalMinutes.value
          : this.intervalMinutes,
      debounceSeconds: data.debounceSeconds.present
          ? data.debounceSeconds.value
          : this.debounceSeconds,
      conflictPolicy: data.conflictPolicy.present
          ? data.conflictPolicy.value
          : this.conflictPolicy,
      conflictSuffix: data.conflictSuffix.present
          ? data.conflictSuffix.value
          : this.conflictSuffix,
      maxDeleteCount: data.maxDeleteCount.present
          ? data.maxDeleteCount.value
          : this.maxDeleteCount,
      maxDeletePercent: data.maxDeletePercent.present
          ? data.maxDeletePercent.value
          : this.maxDeletePercent,
      trashEnabled: data.trashEnabled.present
          ? data.trashEnabled.value
          : this.trashEnabled,
      trashPath: data.trashPath.present ? data.trashPath.value : this.trashPath,
      trashRetentionDays: data.trashRetentionDays.present
          ? data.trashRetentionDays.value
          : this.trashRetentionDays,
      encryptionMode: data.encryptionMode.present
          ? data.encryptionMode.value
          : this.encryptionMode,
      cryptKeyId: data.cryptKeyId.present
          ? data.cryptKeyId.value
          : this.cryptKeyId,
      networkConstraint: data.networkConstraint.present
          ? data.networkConstraint.value
          : this.networkConstraint,
      batteryAware: data.batteryAware.present
          ? data.batteryAware.value
          : this.batteryAware,
      chargingOnly: data.chargingOnly.present
          ? data.chargingOnly.value
          : this.chargingOnly,
      status: data.status.present ? data.status.value : this.status,
      needsResync: data.needsResync.present
          ? data.needsResync.value
          : this.needsResync,
      lastRunId: data.lastRunId.present ? data.lastRunId.value : this.lastRunId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      excludeJson: data.excludeJson.present
          ? data.excludeJson.value
          : this.excludeJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncPairRecord(')
          ..write('id: $id, ')
          ..write('repositoryId: $repositoryId, ')
          ..write('name: $name, ')
          ..write('sourcesJson: $sourcesJson, ')
          ..write('destinationsJson: $destinationsJson, ')
          ..write('mode: $mode, ')
          ..write('enabled: $enabled, ')
          ..write('includeSourceFolder: $includeSourceFolder, ')
          ..write('destinationPrefix: $destinationPrefix, ')
          ..write('filtersJson: $filtersJson, ')
          ..write('scheduleType: $scheduleType, ')
          ..write('intervalMinutes: $intervalMinutes, ')
          ..write('debounceSeconds: $debounceSeconds, ')
          ..write('conflictPolicy: $conflictPolicy, ')
          ..write('conflictSuffix: $conflictSuffix, ')
          ..write('maxDeleteCount: $maxDeleteCount, ')
          ..write('maxDeletePercent: $maxDeletePercent, ')
          ..write('trashEnabled: $trashEnabled, ')
          ..write('trashPath: $trashPath, ')
          ..write('trashRetentionDays: $trashRetentionDays, ')
          ..write('encryptionMode: $encryptionMode, ')
          ..write('cryptKeyId: $cryptKeyId, ')
          ..write('networkConstraint: $networkConstraint, ')
          ..write('batteryAware: $batteryAware, ')
          ..write('chargingOnly: $chargingOnly, ')
          ..write('status: $status, ')
          ..write('needsResync: $needsResync, ')
          ..write('lastRunId: $lastRunId, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('excludeJson: $excludeJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    repositoryId,
    name,
    sourcesJson,
    destinationsJson,
    mode,
    enabled,
    includeSourceFolder,
    destinationPrefix,
    filtersJson,
    scheduleType,
    intervalMinutes,
    debounceSeconds,
    conflictPolicy,
    conflictSuffix,
    maxDeleteCount,
    maxDeletePercent,
    trashEnabled,
    trashPath,
    trashRetentionDays,
    encryptionMode,
    cryptKeyId,
    networkConstraint,
    batteryAware,
    chargingOnly,
    status,
    needsResync,
    lastRunId,
    createdAt,
    updatedAt,
    excludeJson,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncPairRecord &&
          other.id == this.id &&
          other.repositoryId == this.repositoryId &&
          other.name == this.name &&
          other.sourcesJson == this.sourcesJson &&
          other.destinationsJson == this.destinationsJson &&
          other.mode == this.mode &&
          other.enabled == this.enabled &&
          other.includeSourceFolder == this.includeSourceFolder &&
          other.destinationPrefix == this.destinationPrefix &&
          other.filtersJson == this.filtersJson &&
          other.scheduleType == this.scheduleType &&
          other.intervalMinutes == this.intervalMinutes &&
          other.debounceSeconds == this.debounceSeconds &&
          other.conflictPolicy == this.conflictPolicy &&
          other.conflictSuffix == this.conflictSuffix &&
          other.maxDeleteCount == this.maxDeleteCount &&
          other.maxDeletePercent == this.maxDeletePercent &&
          other.trashEnabled == this.trashEnabled &&
          other.trashPath == this.trashPath &&
          other.trashRetentionDays == this.trashRetentionDays &&
          other.encryptionMode == this.encryptionMode &&
          other.cryptKeyId == this.cryptKeyId &&
          other.networkConstraint == this.networkConstraint &&
          other.batteryAware == this.batteryAware &&
          other.chargingOnly == this.chargingOnly &&
          other.status == this.status &&
          other.needsResync == this.needsResync &&
          other.lastRunId == this.lastRunId &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt &&
          other.excludeJson == this.excludeJson);
}

class SyncPairsCompanion extends UpdateCompanion<SyncPairRecord> {
  final Value<String> id;
  final Value<String> repositoryId;
  final Value<String> name;
  final Value<String> sourcesJson;
  final Value<String> destinationsJson;
  final Value<String> mode;
  final Value<bool> enabled;
  final Value<bool> includeSourceFolder;
  final Value<String> destinationPrefix;
  final Value<String> filtersJson;
  final Value<String> scheduleType;
  final Value<int> intervalMinutes;
  final Value<int> debounceSeconds;
  final Value<String> conflictPolicy;
  final Value<String> conflictSuffix;
  final Value<int> maxDeleteCount;
  final Value<double> maxDeletePercent;
  final Value<bool> trashEnabled;
  final Value<String> trashPath;
  final Value<int> trashRetentionDays;
  final Value<String> encryptionMode;
  final Value<String?> cryptKeyId;
  final Value<String> networkConstraint;
  final Value<bool> batteryAware;
  final Value<bool> chargingOnly;
  final Value<String> status;
  final Value<bool> needsResync;
  final Value<String?> lastRunId;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<String> excludeJson;
  final Value<int> rowid;
  const SyncPairsCompanion({
    this.id = const Value.absent(),
    this.repositoryId = const Value.absent(),
    this.name = const Value.absent(),
    this.sourcesJson = const Value.absent(),
    this.destinationsJson = const Value.absent(),
    this.mode = const Value.absent(),
    this.enabled = const Value.absent(),
    this.includeSourceFolder = const Value.absent(),
    this.destinationPrefix = const Value.absent(),
    this.filtersJson = const Value.absent(),
    this.scheduleType = const Value.absent(),
    this.intervalMinutes = const Value.absent(),
    this.debounceSeconds = const Value.absent(),
    this.conflictPolicy = const Value.absent(),
    this.conflictSuffix = const Value.absent(),
    this.maxDeleteCount = const Value.absent(),
    this.maxDeletePercent = const Value.absent(),
    this.trashEnabled = const Value.absent(),
    this.trashPath = const Value.absent(),
    this.trashRetentionDays = const Value.absent(),
    this.encryptionMode = const Value.absent(),
    this.cryptKeyId = const Value.absent(),
    this.networkConstraint = const Value.absent(),
    this.batteryAware = const Value.absent(),
    this.chargingOnly = const Value.absent(),
    this.status = const Value.absent(),
    this.needsResync = const Value.absent(),
    this.lastRunId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.excludeJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncPairsCompanion.insert({
    required String id,
    required String repositoryId,
    required String name,
    this.sourcesJson = const Value.absent(),
    this.destinationsJson = const Value.absent(),
    this.mode = const Value.absent(),
    this.enabled = const Value.absent(),
    this.includeSourceFolder = const Value.absent(),
    this.destinationPrefix = const Value.absent(),
    this.filtersJson = const Value.absent(),
    this.scheduleType = const Value.absent(),
    this.intervalMinutes = const Value.absent(),
    this.debounceSeconds = const Value.absent(),
    this.conflictPolicy = const Value.absent(),
    this.conflictSuffix = const Value.absent(),
    this.maxDeleteCount = const Value.absent(),
    this.maxDeletePercent = const Value.absent(),
    this.trashEnabled = const Value.absent(),
    this.trashPath = const Value.absent(),
    this.trashRetentionDays = const Value.absent(),
    this.encryptionMode = const Value.absent(),
    this.cryptKeyId = const Value.absent(),
    this.networkConstraint = const Value.absent(),
    this.batteryAware = const Value.absent(),
    this.chargingOnly = const Value.absent(),
    this.status = const Value.absent(),
    this.needsResync = const Value.absent(),
    this.lastRunId = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.excludeJson = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       repositoryId = Value(repositoryId),
       name = Value(name),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<SyncPairRecord> custom({
    Expression<String>? id,
    Expression<String>? repositoryId,
    Expression<String>? name,
    Expression<String>? sourcesJson,
    Expression<String>? destinationsJson,
    Expression<String>? mode,
    Expression<bool>? enabled,
    Expression<bool>? includeSourceFolder,
    Expression<String>? destinationPrefix,
    Expression<String>? filtersJson,
    Expression<String>? scheduleType,
    Expression<int>? intervalMinutes,
    Expression<int>? debounceSeconds,
    Expression<String>? conflictPolicy,
    Expression<String>? conflictSuffix,
    Expression<int>? maxDeleteCount,
    Expression<double>? maxDeletePercent,
    Expression<bool>? trashEnabled,
    Expression<String>? trashPath,
    Expression<int>? trashRetentionDays,
    Expression<String>? encryptionMode,
    Expression<String>? cryptKeyId,
    Expression<String>? networkConstraint,
    Expression<bool>? batteryAware,
    Expression<bool>? chargingOnly,
    Expression<String>? status,
    Expression<bool>? needsResync,
    Expression<String>? lastRunId,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<String>? excludeJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (repositoryId != null) 'repository_id': repositoryId,
      if (name != null) 'name': name,
      if (sourcesJson != null) 'sources_json': sourcesJson,
      if (destinationsJson != null) 'destinations_json': destinationsJson,
      if (mode != null) 'mode': mode,
      if (enabled != null) 'enabled': enabled,
      if (includeSourceFolder != null)
        'include_source_folder': includeSourceFolder,
      if (destinationPrefix != null) 'destination_prefix': destinationPrefix,
      if (filtersJson != null) 'filters_json': filtersJson,
      if (scheduleType != null) 'schedule_type': scheduleType,
      if (intervalMinutes != null) 'interval_minutes': intervalMinutes,
      if (debounceSeconds != null) 'debounce_seconds': debounceSeconds,
      if (conflictPolicy != null) 'conflict_policy': conflictPolicy,
      if (conflictSuffix != null) 'conflict_suffix': conflictSuffix,
      if (maxDeleteCount != null) 'max_delete_count': maxDeleteCount,
      if (maxDeletePercent != null) 'max_delete_percent': maxDeletePercent,
      if (trashEnabled != null) 'trash_enabled': trashEnabled,
      if (trashPath != null) 'trash_path': trashPath,
      if (trashRetentionDays != null)
        'trash_retention_days': trashRetentionDays,
      if (encryptionMode != null) 'encryption_mode': encryptionMode,
      if (cryptKeyId != null) 'crypt_key_id': cryptKeyId,
      if (networkConstraint != null) 'network_constraint': networkConstraint,
      if (batteryAware != null) 'battery_aware': batteryAware,
      if (chargingOnly != null) 'charging_only': chargingOnly,
      if (status != null) 'status': status,
      if (needsResync != null) 'needs_resync': needsResync,
      if (lastRunId != null) 'last_run_id': lastRunId,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (excludeJson != null) 'exclude_json': excludeJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncPairsCompanion copyWith({
    Value<String>? id,
    Value<String>? repositoryId,
    Value<String>? name,
    Value<String>? sourcesJson,
    Value<String>? destinationsJson,
    Value<String>? mode,
    Value<bool>? enabled,
    Value<bool>? includeSourceFolder,
    Value<String>? destinationPrefix,
    Value<String>? filtersJson,
    Value<String>? scheduleType,
    Value<int>? intervalMinutes,
    Value<int>? debounceSeconds,
    Value<String>? conflictPolicy,
    Value<String>? conflictSuffix,
    Value<int>? maxDeleteCount,
    Value<double>? maxDeletePercent,
    Value<bool>? trashEnabled,
    Value<String>? trashPath,
    Value<int>? trashRetentionDays,
    Value<String>? encryptionMode,
    Value<String?>? cryptKeyId,
    Value<String>? networkConstraint,
    Value<bool>? batteryAware,
    Value<bool>? chargingOnly,
    Value<String>? status,
    Value<bool>? needsResync,
    Value<String?>? lastRunId,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<String>? excludeJson,
    Value<int>? rowid,
  }) {
    return SyncPairsCompanion(
      id: id ?? this.id,
      repositoryId: repositoryId ?? this.repositoryId,
      name: name ?? this.name,
      sourcesJson: sourcesJson ?? this.sourcesJson,
      destinationsJson: destinationsJson ?? this.destinationsJson,
      mode: mode ?? this.mode,
      enabled: enabled ?? this.enabled,
      includeSourceFolder: includeSourceFolder ?? this.includeSourceFolder,
      destinationPrefix: destinationPrefix ?? this.destinationPrefix,
      filtersJson: filtersJson ?? this.filtersJson,
      scheduleType: scheduleType ?? this.scheduleType,
      intervalMinutes: intervalMinutes ?? this.intervalMinutes,
      debounceSeconds: debounceSeconds ?? this.debounceSeconds,
      conflictPolicy: conflictPolicy ?? this.conflictPolicy,
      conflictSuffix: conflictSuffix ?? this.conflictSuffix,
      maxDeleteCount: maxDeleteCount ?? this.maxDeleteCount,
      maxDeletePercent: maxDeletePercent ?? this.maxDeletePercent,
      trashEnabled: trashEnabled ?? this.trashEnabled,
      trashPath: trashPath ?? this.trashPath,
      trashRetentionDays: trashRetentionDays ?? this.trashRetentionDays,
      encryptionMode: encryptionMode ?? this.encryptionMode,
      cryptKeyId: cryptKeyId ?? this.cryptKeyId,
      networkConstraint: networkConstraint ?? this.networkConstraint,
      batteryAware: batteryAware ?? this.batteryAware,
      chargingOnly: chargingOnly ?? this.chargingOnly,
      status: status ?? this.status,
      needsResync: needsResync ?? this.needsResync,
      lastRunId: lastRunId ?? this.lastRunId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      excludeJson: excludeJson ?? this.excludeJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (repositoryId.present) {
      map['repository_id'] = Variable<String>(repositoryId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (sourcesJson.present) {
      map['sources_json'] = Variable<String>(sourcesJson.value);
    }
    if (destinationsJson.present) {
      map['destinations_json'] = Variable<String>(destinationsJson.value);
    }
    if (mode.present) {
      map['mode'] = Variable<String>(mode.value);
    }
    if (enabled.present) {
      map['enabled'] = Variable<bool>(enabled.value);
    }
    if (includeSourceFolder.present) {
      map['include_source_folder'] = Variable<bool>(includeSourceFolder.value);
    }
    if (destinationPrefix.present) {
      map['destination_prefix'] = Variable<String>(destinationPrefix.value);
    }
    if (filtersJson.present) {
      map['filters_json'] = Variable<String>(filtersJson.value);
    }
    if (scheduleType.present) {
      map['schedule_type'] = Variable<String>(scheduleType.value);
    }
    if (intervalMinutes.present) {
      map['interval_minutes'] = Variable<int>(intervalMinutes.value);
    }
    if (debounceSeconds.present) {
      map['debounce_seconds'] = Variable<int>(debounceSeconds.value);
    }
    if (conflictPolicy.present) {
      map['conflict_policy'] = Variable<String>(conflictPolicy.value);
    }
    if (conflictSuffix.present) {
      map['conflict_suffix'] = Variable<String>(conflictSuffix.value);
    }
    if (maxDeleteCount.present) {
      map['max_delete_count'] = Variable<int>(maxDeleteCount.value);
    }
    if (maxDeletePercent.present) {
      map['max_delete_percent'] = Variable<double>(maxDeletePercent.value);
    }
    if (trashEnabled.present) {
      map['trash_enabled'] = Variable<bool>(trashEnabled.value);
    }
    if (trashPath.present) {
      map['trash_path'] = Variable<String>(trashPath.value);
    }
    if (trashRetentionDays.present) {
      map['trash_retention_days'] = Variable<int>(trashRetentionDays.value);
    }
    if (encryptionMode.present) {
      map['encryption_mode'] = Variable<String>(encryptionMode.value);
    }
    if (cryptKeyId.present) {
      map['crypt_key_id'] = Variable<String>(cryptKeyId.value);
    }
    if (networkConstraint.present) {
      map['network_constraint'] = Variable<String>(networkConstraint.value);
    }
    if (batteryAware.present) {
      map['battery_aware'] = Variable<bool>(batteryAware.value);
    }
    if (chargingOnly.present) {
      map['charging_only'] = Variable<bool>(chargingOnly.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (needsResync.present) {
      map['needs_resync'] = Variable<bool>(needsResync.value);
    }
    if (lastRunId.present) {
      map['last_run_id'] = Variable<String>(lastRunId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (excludeJson.present) {
      map['exclude_json'] = Variable<String>(excludeJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncPairsCompanion(')
          ..write('id: $id, ')
          ..write('repositoryId: $repositoryId, ')
          ..write('name: $name, ')
          ..write('sourcesJson: $sourcesJson, ')
          ..write('destinationsJson: $destinationsJson, ')
          ..write('mode: $mode, ')
          ..write('enabled: $enabled, ')
          ..write('includeSourceFolder: $includeSourceFolder, ')
          ..write('destinationPrefix: $destinationPrefix, ')
          ..write('filtersJson: $filtersJson, ')
          ..write('scheduleType: $scheduleType, ')
          ..write('intervalMinutes: $intervalMinutes, ')
          ..write('debounceSeconds: $debounceSeconds, ')
          ..write('conflictPolicy: $conflictPolicy, ')
          ..write('conflictSuffix: $conflictSuffix, ')
          ..write('maxDeleteCount: $maxDeleteCount, ')
          ..write('maxDeletePercent: $maxDeletePercent, ')
          ..write('trashEnabled: $trashEnabled, ')
          ..write('trashPath: $trashPath, ')
          ..write('trashRetentionDays: $trashRetentionDays, ')
          ..write('encryptionMode: $encryptionMode, ')
          ..write('cryptKeyId: $cryptKeyId, ')
          ..write('networkConstraint: $networkConstraint, ')
          ..write('batteryAware: $batteryAware, ')
          ..write('chargingOnly: $chargingOnly, ')
          ..write('status: $status, ')
          ..write('needsResync: $needsResync, ')
          ..write('lastRunId: $lastRunId, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('excludeJson: $excludeJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncPairTombstonesTable extends SyncPairTombstones
    with TableInfo<$SyncPairTombstonesTable, SyncPairTombstoneRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncPairTombstonesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deletedAtMeta = const VerificationMeta(
    'deletedAt',
  );
  @override
  late final GeneratedColumn<int> deletedAt = GeneratedColumn<int>(
    'deleted_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, deletedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_pair_tombstones';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncPairTombstoneRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('deleted_at')) {
      context.handle(
        _deletedAtMeta,
        deletedAt.isAcceptableOrUnknown(data['deleted_at']!, _deletedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_deletedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SyncPairTombstoneRecord map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncPairTombstoneRecord(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      deletedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}deleted_at'],
      )!,
    );
  }

  @override
  $SyncPairTombstonesTable createAlias(String alias) {
    return $SyncPairTombstonesTable(attachedDatabase, alias);
  }
}

class SyncPairTombstoneRecord extends DataClass
    implements Insertable<SyncPairTombstoneRecord> {
  final String id;
  final int deletedAt;
  const SyncPairTombstoneRecord({required this.id, required this.deletedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['deleted_at'] = Variable<int>(deletedAt);
    return map;
  }

  SyncPairTombstonesCompanion toCompanion(bool nullToAbsent) {
    return SyncPairTombstonesCompanion(
      id: Value(id),
      deletedAt: Value(deletedAt),
    );
  }

  factory SyncPairTombstoneRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncPairTombstoneRecord(
      id: serializer.fromJson<String>(json['id']),
      deletedAt: serializer.fromJson<int>(json['deletedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'deletedAt': serializer.toJson<int>(deletedAt),
    };
  }

  SyncPairTombstoneRecord copyWith({String? id, int? deletedAt}) =>
      SyncPairTombstoneRecord(
        id: id ?? this.id,
        deletedAt: deletedAt ?? this.deletedAt,
      );
  SyncPairTombstoneRecord copyWithCompanion(SyncPairTombstonesCompanion data) {
    return SyncPairTombstoneRecord(
      id: data.id.present ? data.id.value : this.id,
      deletedAt: data.deletedAt.present ? data.deletedAt.value : this.deletedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncPairTombstoneRecord(')
          ..write('id: $id, ')
          ..write('deletedAt: $deletedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, deletedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncPairTombstoneRecord &&
          other.id == this.id &&
          other.deletedAt == this.deletedAt);
}

class SyncPairTombstonesCompanion
    extends UpdateCompanion<SyncPairTombstoneRecord> {
  final Value<String> id;
  final Value<int> deletedAt;
  final Value<int> rowid;
  const SyncPairTombstonesCompanion({
    this.id = const Value.absent(),
    this.deletedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncPairTombstonesCompanion.insert({
    required String id,
    required int deletedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       deletedAt = Value(deletedAt);
  static Insertable<SyncPairTombstoneRecord> custom({
    Expression<String>? id,
    Expression<int>? deletedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (deletedAt != null) 'deleted_at': deletedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncPairTombstonesCompanion copyWith({
    Value<String>? id,
    Value<int>? deletedAt,
    Value<int>? rowid,
  }) {
    return SyncPairTombstonesCompanion(
      id: id ?? this.id,
      deletedAt: deletedAt ?? this.deletedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (deletedAt.present) {
      map['deleted_at'] = Variable<int>(deletedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncPairTombstonesCompanion(')
          ..write('id: $id, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncRunsTable extends SyncRuns
    with TableInfo<$SyncRunsTable, SyncRunRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncRunsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pairIdMeta = const VerificationMeta('pairId');
  @override
  late final GeneratedColumn<String> pairId = GeneratedColumn<String>(
    'pair_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _triggerTypeMeta = const VerificationMeta(
    'triggerType',
  );
  @override
  late final GeneratedColumn<String> triggerType = GeneratedColumn<String>(
    'trigger_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('manual'),
  );
  static const VerificationMeta _modeMeta = const VerificationMeta('mode');
  @override
  late final GeneratedColumn<String> mode = GeneratedColumn<String>(
    'mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('copy'),
  );
  static const VerificationMeta _dryRunMeta = const VerificationMeta('dryRun');
  @override
  late final GeneratedColumn<bool> dryRun = GeneratedColumn<bool>(
    'dry_run',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("dry_run" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('queued'),
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta(
    'startedAt',
  );
  @override
  late final GeneratedColumn<int> startedAt = GeneratedColumn<int>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _finishedAtMeta = const VerificationMeta(
    'finishedAt',
  );
  @override
  late final GeneratedColumn<int> finishedAt = GeneratedColumn<int>(
    'finished_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _heartbeatAtMeta = const VerificationMeta(
    'heartbeatAt',
  );
  @override
  late final GeneratedColumn<int> heartbeatAt = GeneratedColumn<int>(
    'heartbeat_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _attemptMeta = const VerificationMeta(
    'attempt',
  );
  @override
  late final GeneratedColumn<int> attempt = GeneratedColumn<int>(
    'attempt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _statsJsonMeta = const VerificationMeta(
    'statsJson',
  );
  @override
  late final GeneratedColumn<String> statsJson = GeneratedColumn<String>(
    'stats_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _errorMessageMeta = const VerificationMeta(
    'errorMessage',
  );
  @override
  late final GeneratedColumn<String> errorMessage = GeneratedColumn<String>(
    'error_message',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _logPathMeta = const VerificationMeta(
    'logPath',
  );
  @override
  late final GeneratedColumn<String> logPath = GeneratedColumn<String>(
    'log_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    pairId,
    triggerType,
    mode,
    dryRun,
    status,
    startedAt,
    finishedAt,
    heartbeatAt,
    attempt,
    statsJson,
    errorMessage,
    logPath,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_runs';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncRunRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('pair_id')) {
      context.handle(
        _pairIdMeta,
        pairId.isAcceptableOrUnknown(data['pair_id']!, _pairIdMeta),
      );
    } else if (isInserting) {
      context.missing(_pairIdMeta);
    }
    if (data.containsKey('trigger_type')) {
      context.handle(
        _triggerTypeMeta,
        triggerType.isAcceptableOrUnknown(
          data['trigger_type']!,
          _triggerTypeMeta,
        ),
      );
    }
    if (data.containsKey('mode')) {
      context.handle(
        _modeMeta,
        mode.isAcceptableOrUnknown(data['mode']!, _modeMeta),
      );
    }
    if (data.containsKey('dry_run')) {
      context.handle(
        _dryRunMeta,
        dryRun.isAcceptableOrUnknown(data['dry_run']!, _dryRunMeta),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('finished_at')) {
      context.handle(
        _finishedAtMeta,
        finishedAt.isAcceptableOrUnknown(data['finished_at']!, _finishedAtMeta),
      );
    }
    if (data.containsKey('heartbeat_at')) {
      context.handle(
        _heartbeatAtMeta,
        heartbeatAt.isAcceptableOrUnknown(
          data['heartbeat_at']!,
          _heartbeatAtMeta,
        ),
      );
    }
    if (data.containsKey('attempt')) {
      context.handle(
        _attemptMeta,
        attempt.isAcceptableOrUnknown(data['attempt']!, _attemptMeta),
      );
    }
    if (data.containsKey('stats_json')) {
      context.handle(
        _statsJsonMeta,
        statsJson.isAcceptableOrUnknown(data['stats_json']!, _statsJsonMeta),
      );
    }
    if (data.containsKey('error_message')) {
      context.handle(
        _errorMessageMeta,
        errorMessage.isAcceptableOrUnknown(
          data['error_message']!,
          _errorMessageMeta,
        ),
      );
    }
    if (data.containsKey('log_path')) {
      context.handle(
        _logPathMeta,
        logPath.isAcceptableOrUnknown(data['log_path']!, _logPathMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SyncRunRecord map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncRunRecord(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      pairId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pair_id'],
      )!,
      triggerType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trigger_type'],
      )!,
      mode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mode'],
      )!,
      dryRun: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}dry_run'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}started_at'],
      )!,
      finishedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}finished_at'],
      ),
      heartbeatAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}heartbeat_at'],
      ),
      attempt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempt'],
      )!,
      statsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}stats_json'],
      )!,
      errorMessage: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error_message'],
      ),
      logPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}log_path'],
      ),
    );
  }

  @override
  $SyncRunsTable createAlias(String alias) {
    return $SyncRunsTable(attachedDatabase, alias);
  }
}

class SyncRunRecord extends DataClass implements Insertable<SyncRunRecord> {
  final String id;
  final String pairId;
  final String triggerType;
  final String mode;
  final bool dryRun;
  final String status;
  final int startedAt;
  final int? finishedAt;
  final int? heartbeatAt;
  final int attempt;
  final String statsJson;
  final String? errorMessage;
  final String? logPath;
  const SyncRunRecord({
    required this.id,
    required this.pairId,
    required this.triggerType,
    required this.mode,
    required this.dryRun,
    required this.status,
    required this.startedAt,
    this.finishedAt,
    this.heartbeatAt,
    required this.attempt,
    required this.statsJson,
    this.errorMessage,
    this.logPath,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['pair_id'] = Variable<String>(pairId);
    map['trigger_type'] = Variable<String>(triggerType);
    map['mode'] = Variable<String>(mode);
    map['dry_run'] = Variable<bool>(dryRun);
    map['status'] = Variable<String>(status);
    map['started_at'] = Variable<int>(startedAt);
    if (!nullToAbsent || finishedAt != null) {
      map['finished_at'] = Variable<int>(finishedAt);
    }
    if (!nullToAbsent || heartbeatAt != null) {
      map['heartbeat_at'] = Variable<int>(heartbeatAt);
    }
    map['attempt'] = Variable<int>(attempt);
    map['stats_json'] = Variable<String>(statsJson);
    if (!nullToAbsent || errorMessage != null) {
      map['error_message'] = Variable<String>(errorMessage);
    }
    if (!nullToAbsent || logPath != null) {
      map['log_path'] = Variable<String>(logPath);
    }
    return map;
  }

  SyncRunsCompanion toCompanion(bool nullToAbsent) {
    return SyncRunsCompanion(
      id: Value(id),
      pairId: Value(pairId),
      triggerType: Value(triggerType),
      mode: Value(mode),
      dryRun: Value(dryRun),
      status: Value(status),
      startedAt: Value(startedAt),
      finishedAt: finishedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(finishedAt),
      heartbeatAt: heartbeatAt == null && nullToAbsent
          ? const Value.absent()
          : Value(heartbeatAt),
      attempt: Value(attempt),
      statsJson: Value(statsJson),
      errorMessage: errorMessage == null && nullToAbsent
          ? const Value.absent()
          : Value(errorMessage),
      logPath: logPath == null && nullToAbsent
          ? const Value.absent()
          : Value(logPath),
    );
  }

  factory SyncRunRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncRunRecord(
      id: serializer.fromJson<String>(json['id']),
      pairId: serializer.fromJson<String>(json['pairId']),
      triggerType: serializer.fromJson<String>(json['triggerType']),
      mode: serializer.fromJson<String>(json['mode']),
      dryRun: serializer.fromJson<bool>(json['dryRun']),
      status: serializer.fromJson<String>(json['status']),
      startedAt: serializer.fromJson<int>(json['startedAt']),
      finishedAt: serializer.fromJson<int?>(json['finishedAt']),
      heartbeatAt: serializer.fromJson<int?>(json['heartbeatAt']),
      attempt: serializer.fromJson<int>(json['attempt']),
      statsJson: serializer.fromJson<String>(json['statsJson']),
      errorMessage: serializer.fromJson<String?>(json['errorMessage']),
      logPath: serializer.fromJson<String?>(json['logPath']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'pairId': serializer.toJson<String>(pairId),
      'triggerType': serializer.toJson<String>(triggerType),
      'mode': serializer.toJson<String>(mode),
      'dryRun': serializer.toJson<bool>(dryRun),
      'status': serializer.toJson<String>(status),
      'startedAt': serializer.toJson<int>(startedAt),
      'finishedAt': serializer.toJson<int?>(finishedAt),
      'heartbeatAt': serializer.toJson<int?>(heartbeatAt),
      'attempt': serializer.toJson<int>(attempt),
      'statsJson': serializer.toJson<String>(statsJson),
      'errorMessage': serializer.toJson<String?>(errorMessage),
      'logPath': serializer.toJson<String?>(logPath),
    };
  }

  SyncRunRecord copyWith({
    String? id,
    String? pairId,
    String? triggerType,
    String? mode,
    bool? dryRun,
    String? status,
    int? startedAt,
    Value<int?> finishedAt = const Value.absent(),
    Value<int?> heartbeatAt = const Value.absent(),
    int? attempt,
    String? statsJson,
    Value<String?> errorMessage = const Value.absent(),
    Value<String?> logPath = const Value.absent(),
  }) => SyncRunRecord(
    id: id ?? this.id,
    pairId: pairId ?? this.pairId,
    triggerType: triggerType ?? this.triggerType,
    mode: mode ?? this.mode,
    dryRun: dryRun ?? this.dryRun,
    status: status ?? this.status,
    startedAt: startedAt ?? this.startedAt,
    finishedAt: finishedAt.present ? finishedAt.value : this.finishedAt,
    heartbeatAt: heartbeatAt.present ? heartbeatAt.value : this.heartbeatAt,
    attempt: attempt ?? this.attempt,
    statsJson: statsJson ?? this.statsJson,
    errorMessage: errorMessage.present ? errorMessage.value : this.errorMessage,
    logPath: logPath.present ? logPath.value : this.logPath,
  );
  SyncRunRecord copyWithCompanion(SyncRunsCompanion data) {
    return SyncRunRecord(
      id: data.id.present ? data.id.value : this.id,
      pairId: data.pairId.present ? data.pairId.value : this.pairId,
      triggerType: data.triggerType.present
          ? data.triggerType.value
          : this.triggerType,
      mode: data.mode.present ? data.mode.value : this.mode,
      dryRun: data.dryRun.present ? data.dryRun.value : this.dryRun,
      status: data.status.present ? data.status.value : this.status,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      finishedAt: data.finishedAt.present
          ? data.finishedAt.value
          : this.finishedAt,
      heartbeatAt: data.heartbeatAt.present
          ? data.heartbeatAt.value
          : this.heartbeatAt,
      attempt: data.attempt.present ? data.attempt.value : this.attempt,
      statsJson: data.statsJson.present ? data.statsJson.value : this.statsJson,
      errorMessage: data.errorMessage.present
          ? data.errorMessage.value
          : this.errorMessage,
      logPath: data.logPath.present ? data.logPath.value : this.logPath,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncRunRecord(')
          ..write('id: $id, ')
          ..write('pairId: $pairId, ')
          ..write('triggerType: $triggerType, ')
          ..write('mode: $mode, ')
          ..write('dryRun: $dryRun, ')
          ..write('status: $status, ')
          ..write('startedAt: $startedAt, ')
          ..write('finishedAt: $finishedAt, ')
          ..write('heartbeatAt: $heartbeatAt, ')
          ..write('attempt: $attempt, ')
          ..write('statsJson: $statsJson, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('logPath: $logPath')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    pairId,
    triggerType,
    mode,
    dryRun,
    status,
    startedAt,
    finishedAt,
    heartbeatAt,
    attempt,
    statsJson,
    errorMessage,
    logPath,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncRunRecord &&
          other.id == this.id &&
          other.pairId == this.pairId &&
          other.triggerType == this.triggerType &&
          other.mode == this.mode &&
          other.dryRun == this.dryRun &&
          other.status == this.status &&
          other.startedAt == this.startedAt &&
          other.finishedAt == this.finishedAt &&
          other.heartbeatAt == this.heartbeatAt &&
          other.attempt == this.attempt &&
          other.statsJson == this.statsJson &&
          other.errorMessage == this.errorMessage &&
          other.logPath == this.logPath);
}

class SyncRunsCompanion extends UpdateCompanion<SyncRunRecord> {
  final Value<String> id;
  final Value<String> pairId;
  final Value<String> triggerType;
  final Value<String> mode;
  final Value<bool> dryRun;
  final Value<String> status;
  final Value<int> startedAt;
  final Value<int?> finishedAt;
  final Value<int?> heartbeatAt;
  final Value<int> attempt;
  final Value<String> statsJson;
  final Value<String?> errorMessage;
  final Value<String?> logPath;
  final Value<int> rowid;
  const SyncRunsCompanion({
    this.id = const Value.absent(),
    this.pairId = const Value.absent(),
    this.triggerType = const Value.absent(),
    this.mode = const Value.absent(),
    this.dryRun = const Value.absent(),
    this.status = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.finishedAt = const Value.absent(),
    this.heartbeatAt = const Value.absent(),
    this.attempt = const Value.absent(),
    this.statsJson = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.logPath = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncRunsCompanion.insert({
    required String id,
    required String pairId,
    this.triggerType = const Value.absent(),
    this.mode = const Value.absent(),
    this.dryRun = const Value.absent(),
    this.status = const Value.absent(),
    required int startedAt,
    this.finishedAt = const Value.absent(),
    this.heartbeatAt = const Value.absent(),
    this.attempt = const Value.absent(),
    this.statsJson = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.logPath = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       pairId = Value(pairId),
       startedAt = Value(startedAt);
  static Insertable<SyncRunRecord> custom({
    Expression<String>? id,
    Expression<String>? pairId,
    Expression<String>? triggerType,
    Expression<String>? mode,
    Expression<bool>? dryRun,
    Expression<String>? status,
    Expression<int>? startedAt,
    Expression<int>? finishedAt,
    Expression<int>? heartbeatAt,
    Expression<int>? attempt,
    Expression<String>? statsJson,
    Expression<String>? errorMessage,
    Expression<String>? logPath,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (pairId != null) 'pair_id': pairId,
      if (triggerType != null) 'trigger_type': triggerType,
      if (mode != null) 'mode': mode,
      if (dryRun != null) 'dry_run': dryRun,
      if (status != null) 'status': status,
      if (startedAt != null) 'started_at': startedAt,
      if (finishedAt != null) 'finished_at': finishedAt,
      if (heartbeatAt != null) 'heartbeat_at': heartbeatAt,
      if (attempt != null) 'attempt': attempt,
      if (statsJson != null) 'stats_json': statsJson,
      if (errorMessage != null) 'error_message': errorMessage,
      if (logPath != null) 'log_path': logPath,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncRunsCompanion copyWith({
    Value<String>? id,
    Value<String>? pairId,
    Value<String>? triggerType,
    Value<String>? mode,
    Value<bool>? dryRun,
    Value<String>? status,
    Value<int>? startedAt,
    Value<int?>? finishedAt,
    Value<int?>? heartbeatAt,
    Value<int>? attempt,
    Value<String>? statsJson,
    Value<String?>? errorMessage,
    Value<String?>? logPath,
    Value<int>? rowid,
  }) {
    return SyncRunsCompanion(
      id: id ?? this.id,
      pairId: pairId ?? this.pairId,
      triggerType: triggerType ?? this.triggerType,
      mode: mode ?? this.mode,
      dryRun: dryRun ?? this.dryRun,
      status: status ?? this.status,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      heartbeatAt: heartbeatAt ?? this.heartbeatAt,
      attempt: attempt ?? this.attempt,
      statsJson: statsJson ?? this.statsJson,
      errorMessage: errorMessage ?? this.errorMessage,
      logPath: logPath ?? this.logPath,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (pairId.present) {
      map['pair_id'] = Variable<String>(pairId.value);
    }
    if (triggerType.present) {
      map['trigger_type'] = Variable<String>(triggerType.value);
    }
    if (mode.present) {
      map['mode'] = Variable<String>(mode.value);
    }
    if (dryRun.present) {
      map['dry_run'] = Variable<bool>(dryRun.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<int>(startedAt.value);
    }
    if (finishedAt.present) {
      map['finished_at'] = Variable<int>(finishedAt.value);
    }
    if (heartbeatAt.present) {
      map['heartbeat_at'] = Variable<int>(heartbeatAt.value);
    }
    if (attempt.present) {
      map['attempt'] = Variable<int>(attempt.value);
    }
    if (statsJson.present) {
      map['stats_json'] = Variable<String>(statsJson.value);
    }
    if (errorMessage.present) {
      map['error_message'] = Variable<String>(errorMessage.value);
    }
    if (logPath.present) {
      map['log_path'] = Variable<String>(logPath.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncRunsCompanion(')
          ..write('id: $id, ')
          ..write('pairId: $pairId, ')
          ..write('triggerType: $triggerType, ')
          ..write('mode: $mode, ')
          ..write('dryRun: $dryRun, ')
          ..write('status: $status, ')
          ..write('startedAt: $startedAt, ')
          ..write('finishedAt: $finishedAt, ')
          ..write('heartbeatAt: $heartbeatAt, ')
          ..write('attempt: $attempt, ')
          ..write('statsJson: $statsJson, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('logPath: $logPath, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncConflictsTable extends SyncConflicts
    with TableInfo<$SyncConflictsTable, SyncConflictRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncConflictsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pairIdMeta = const VerificationMeta('pairId');
  @override
  late final GeneratedColumn<String> pairId = GeneratedColumn<String>(
    'pair_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pathMeta = const VerificationMeta('path');
  @override
  late final GeneratedColumn<String> path = GeneratedColumn<String>(
    'path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _localMetaJsonMeta = const VerificationMeta(
    'localMetaJson',
  );
  @override
  late final GeneratedColumn<String> localMetaJson = GeneratedColumn<String>(
    'local_meta_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _remoteMetaJsonMeta = const VerificationMeta(
    'remoteMetaJson',
  );
  @override
  late final GeneratedColumn<String> remoteMetaJson = GeneratedColumn<String>(
    'remote_meta_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _resolutionMeta = const VerificationMeta(
    'resolution',
  );
  @override
  late final GeneratedColumn<String> resolution = GeneratedColumn<String>(
    'resolution',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('unresolved'),
  );
  static const VerificationMeta _resolvedAtMeta = const VerificationMeta(
    'resolvedAt',
  );
  @override
  late final GeneratedColumn<int> resolvedAt = GeneratedColumn<int>(
    'resolved_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    pairId,
    runId,
    path,
    localMetaJson,
    remoteMetaJson,
    resolution,
    resolvedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_conflicts';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncConflictRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('pair_id')) {
      context.handle(
        _pairIdMeta,
        pairId.isAcceptableOrUnknown(data['pair_id']!, _pairIdMeta),
      );
    } else if (isInserting) {
      context.missing(_pairIdMeta);
    }
    if (data.containsKey('run_id')) {
      context.handle(
        _runIdMeta,
        runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta),
      );
    } else if (isInserting) {
      context.missing(_runIdMeta);
    }
    if (data.containsKey('path')) {
      context.handle(
        _pathMeta,
        path.isAcceptableOrUnknown(data['path']!, _pathMeta),
      );
    } else if (isInserting) {
      context.missing(_pathMeta);
    }
    if (data.containsKey('local_meta_json')) {
      context.handle(
        _localMetaJsonMeta,
        localMetaJson.isAcceptableOrUnknown(
          data['local_meta_json']!,
          _localMetaJsonMeta,
        ),
      );
    }
    if (data.containsKey('remote_meta_json')) {
      context.handle(
        _remoteMetaJsonMeta,
        remoteMetaJson.isAcceptableOrUnknown(
          data['remote_meta_json']!,
          _remoteMetaJsonMeta,
        ),
      );
    }
    if (data.containsKey('resolution')) {
      context.handle(
        _resolutionMeta,
        resolution.isAcceptableOrUnknown(data['resolution']!, _resolutionMeta),
      );
    }
    if (data.containsKey('resolved_at')) {
      context.handle(
        _resolvedAtMeta,
        resolvedAt.isAcceptableOrUnknown(data['resolved_at']!, _resolvedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SyncConflictRecord map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncConflictRecord(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      pairId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pair_id'],
      )!,
      runId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}run_id'],
      )!,
      path: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}path'],
      )!,
      localMetaJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_meta_json'],
      )!,
      remoteMetaJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}remote_meta_json'],
      )!,
      resolution: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}resolution'],
      )!,
      resolvedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}resolved_at'],
      ),
    );
  }

  @override
  $SyncConflictsTable createAlias(String alias) {
    return $SyncConflictsTable(attachedDatabase, alias);
  }
}

class SyncConflictRecord extends DataClass
    implements Insertable<SyncConflictRecord> {
  final String id;
  final String pairId;
  final String runId;
  final String path;
  final String localMetaJson;
  final String remoteMetaJson;
  final String resolution;
  final int? resolvedAt;
  const SyncConflictRecord({
    required this.id,
    required this.pairId,
    required this.runId,
    required this.path,
    required this.localMetaJson,
    required this.remoteMetaJson,
    required this.resolution,
    this.resolvedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['pair_id'] = Variable<String>(pairId);
    map['run_id'] = Variable<String>(runId);
    map['path'] = Variable<String>(path);
    map['local_meta_json'] = Variable<String>(localMetaJson);
    map['remote_meta_json'] = Variable<String>(remoteMetaJson);
    map['resolution'] = Variable<String>(resolution);
    if (!nullToAbsent || resolvedAt != null) {
      map['resolved_at'] = Variable<int>(resolvedAt);
    }
    return map;
  }

  SyncConflictsCompanion toCompanion(bool nullToAbsent) {
    return SyncConflictsCompanion(
      id: Value(id),
      pairId: Value(pairId),
      runId: Value(runId),
      path: Value(path),
      localMetaJson: Value(localMetaJson),
      remoteMetaJson: Value(remoteMetaJson),
      resolution: Value(resolution),
      resolvedAt: resolvedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(resolvedAt),
    );
  }

  factory SyncConflictRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncConflictRecord(
      id: serializer.fromJson<String>(json['id']),
      pairId: serializer.fromJson<String>(json['pairId']),
      runId: serializer.fromJson<String>(json['runId']),
      path: serializer.fromJson<String>(json['path']),
      localMetaJson: serializer.fromJson<String>(json['localMetaJson']),
      remoteMetaJson: serializer.fromJson<String>(json['remoteMetaJson']),
      resolution: serializer.fromJson<String>(json['resolution']),
      resolvedAt: serializer.fromJson<int?>(json['resolvedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'pairId': serializer.toJson<String>(pairId),
      'runId': serializer.toJson<String>(runId),
      'path': serializer.toJson<String>(path),
      'localMetaJson': serializer.toJson<String>(localMetaJson),
      'remoteMetaJson': serializer.toJson<String>(remoteMetaJson),
      'resolution': serializer.toJson<String>(resolution),
      'resolvedAt': serializer.toJson<int?>(resolvedAt),
    };
  }

  SyncConflictRecord copyWith({
    String? id,
    String? pairId,
    String? runId,
    String? path,
    String? localMetaJson,
    String? remoteMetaJson,
    String? resolution,
    Value<int?> resolvedAt = const Value.absent(),
  }) => SyncConflictRecord(
    id: id ?? this.id,
    pairId: pairId ?? this.pairId,
    runId: runId ?? this.runId,
    path: path ?? this.path,
    localMetaJson: localMetaJson ?? this.localMetaJson,
    remoteMetaJson: remoteMetaJson ?? this.remoteMetaJson,
    resolution: resolution ?? this.resolution,
    resolvedAt: resolvedAt.present ? resolvedAt.value : this.resolvedAt,
  );
  SyncConflictRecord copyWithCompanion(SyncConflictsCompanion data) {
    return SyncConflictRecord(
      id: data.id.present ? data.id.value : this.id,
      pairId: data.pairId.present ? data.pairId.value : this.pairId,
      runId: data.runId.present ? data.runId.value : this.runId,
      path: data.path.present ? data.path.value : this.path,
      localMetaJson: data.localMetaJson.present
          ? data.localMetaJson.value
          : this.localMetaJson,
      remoteMetaJson: data.remoteMetaJson.present
          ? data.remoteMetaJson.value
          : this.remoteMetaJson,
      resolution: data.resolution.present
          ? data.resolution.value
          : this.resolution,
      resolvedAt: data.resolvedAt.present
          ? data.resolvedAt.value
          : this.resolvedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncConflictRecord(')
          ..write('id: $id, ')
          ..write('pairId: $pairId, ')
          ..write('runId: $runId, ')
          ..write('path: $path, ')
          ..write('localMetaJson: $localMetaJson, ')
          ..write('remoteMetaJson: $remoteMetaJson, ')
          ..write('resolution: $resolution, ')
          ..write('resolvedAt: $resolvedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    pairId,
    runId,
    path,
    localMetaJson,
    remoteMetaJson,
    resolution,
    resolvedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncConflictRecord &&
          other.id == this.id &&
          other.pairId == this.pairId &&
          other.runId == this.runId &&
          other.path == this.path &&
          other.localMetaJson == this.localMetaJson &&
          other.remoteMetaJson == this.remoteMetaJson &&
          other.resolution == this.resolution &&
          other.resolvedAt == this.resolvedAt);
}

class SyncConflictsCompanion extends UpdateCompanion<SyncConflictRecord> {
  final Value<String> id;
  final Value<String> pairId;
  final Value<String> runId;
  final Value<String> path;
  final Value<String> localMetaJson;
  final Value<String> remoteMetaJson;
  final Value<String> resolution;
  final Value<int?> resolvedAt;
  final Value<int> rowid;
  const SyncConflictsCompanion({
    this.id = const Value.absent(),
    this.pairId = const Value.absent(),
    this.runId = const Value.absent(),
    this.path = const Value.absent(),
    this.localMetaJson = const Value.absent(),
    this.remoteMetaJson = const Value.absent(),
    this.resolution = const Value.absent(),
    this.resolvedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncConflictsCompanion.insert({
    required String id,
    required String pairId,
    required String runId,
    required String path,
    this.localMetaJson = const Value.absent(),
    this.remoteMetaJson = const Value.absent(),
    this.resolution = const Value.absent(),
    this.resolvedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       pairId = Value(pairId),
       runId = Value(runId),
       path = Value(path);
  static Insertable<SyncConflictRecord> custom({
    Expression<String>? id,
    Expression<String>? pairId,
    Expression<String>? runId,
    Expression<String>? path,
    Expression<String>? localMetaJson,
    Expression<String>? remoteMetaJson,
    Expression<String>? resolution,
    Expression<int>? resolvedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (pairId != null) 'pair_id': pairId,
      if (runId != null) 'run_id': runId,
      if (path != null) 'path': path,
      if (localMetaJson != null) 'local_meta_json': localMetaJson,
      if (remoteMetaJson != null) 'remote_meta_json': remoteMetaJson,
      if (resolution != null) 'resolution': resolution,
      if (resolvedAt != null) 'resolved_at': resolvedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncConflictsCompanion copyWith({
    Value<String>? id,
    Value<String>? pairId,
    Value<String>? runId,
    Value<String>? path,
    Value<String>? localMetaJson,
    Value<String>? remoteMetaJson,
    Value<String>? resolution,
    Value<int?>? resolvedAt,
    Value<int>? rowid,
  }) {
    return SyncConflictsCompanion(
      id: id ?? this.id,
      pairId: pairId ?? this.pairId,
      runId: runId ?? this.runId,
      path: path ?? this.path,
      localMetaJson: localMetaJson ?? this.localMetaJson,
      remoteMetaJson: remoteMetaJson ?? this.remoteMetaJson,
      resolution: resolution ?? this.resolution,
      resolvedAt: resolvedAt ?? this.resolvedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (pairId.present) {
      map['pair_id'] = Variable<String>(pairId.value);
    }
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (path.present) {
      map['path'] = Variable<String>(path.value);
    }
    if (localMetaJson.present) {
      map['local_meta_json'] = Variable<String>(localMetaJson.value);
    }
    if (remoteMetaJson.present) {
      map['remote_meta_json'] = Variable<String>(remoteMetaJson.value);
    }
    if (resolution.present) {
      map['resolution'] = Variable<String>(resolution.value);
    }
    if (resolvedAt.present) {
      map['resolved_at'] = Variable<int>(resolvedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncConflictsCompanion(')
          ..write('id: $id, ')
          ..write('pairId: $pairId, ')
          ..write('runId: $runId, ')
          ..write('path: $path, ')
          ..write('localMetaJson: $localMetaJson, ')
          ..write('remoteMetaJson: $remoteMetaJson, ')
          ..write('resolution: $resolution, ')
          ..write('resolvedAt: $resolvedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$NewerDatabaseException extends GeneratedDatabase {
  _$NewerDatabaseException(QueryExecutor e) : super(e);
  $NewerDatabaseExceptionManager get managers =>
      $NewerDatabaseExceptionManager(this);
  late final $RepositoriesTable repositories = $RepositoriesTable(this);
  late final $AppPreferencesTable appPreferences = $AppPreferencesTable(this);
  late final $SyncSessionsTable syncSessions = $SyncSessionsTable(this);
  late final $RepositorySnapshotRecordsTable repositorySnapshotRecords =
      $RepositorySnapshotRecordsTable(this);
  late final $SnapshotDirectoryRecordsTable snapshotDirectoryRecords =
      $SnapshotDirectoryRecordsTable(this);
  late final $SnapshotDirectoryTreesTable snapshotDirectoryTrees =
      $SnapshotDirectoryTreesTable(this);
  late final $RepositoryStatsRecordsTable repositoryStatsRecords =
      $RepositoryStatsRecordsTable(this);
  late final $SyncJobsTable syncJobs = $SyncJobsTable(this);
  late final $ConnectionsTable connections = $ConnectionsTable(this);
  late final $SyncPairsTable syncPairs = $SyncPairsTable(this);
  late final $SyncPairTombstonesTable syncPairTombstones =
      $SyncPairTombstonesTable(this);
  late final $SyncRunsTable syncRuns = $SyncRunsTable(this);
  late final $SyncConflictsTable syncConflicts = $SyncConflictsTable(this);
  late final Index syncPairsRepositoryId = Index(
    'sync_pairs_repository_id',
    'CREATE INDEX sync_pairs_repository_id ON sync_pairs (repository_id)',
  );
  late final Index syncRunsPairId = Index(
    'sync_runs_pair_id',
    'CREATE INDEX sync_runs_pair_id ON sync_runs (pair_id)',
  );
  late final Index syncConflictsPairId = Index(
    'sync_conflicts_pair_id',
    'CREATE INDEX sync_conflicts_pair_id ON sync_conflicts (pair_id)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    repositories,
    appPreferences,
    syncSessions,
    repositorySnapshotRecords,
    snapshotDirectoryRecords,
    snapshotDirectoryTrees,
    repositoryStatsRecords,
    syncJobs,
    connections,
    syncPairs,
    syncPairTombstones,
    syncRuns,
    syncConflicts,
    syncPairsRepositoryId,
    syncRunsPairId,
    syncConflictsPairId,
  ];
}

typedef $$RepositoriesTableCreateCompanionBuilder =
    RepositoriesCompanion Function({
      required String id,
      required String name,
      required String path,
      required String password,
      Value<String?> rcloneConfig,
      Value<String> type,
      Value<String> remoteName,
      Value<String> defaultCompression,
      Value<String?> connectionId,
      Value<String> excludeJson,
      Value<int> rowid,
    });
typedef $$RepositoriesTableUpdateCompanionBuilder =
    RepositoriesCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String> path,
      Value<String> password,
      Value<String?> rcloneConfig,
      Value<String> type,
      Value<String> remoteName,
      Value<String> defaultCompression,
      Value<String?> connectionId,
      Value<String> excludeJson,
      Value<int> rowid,
    });

class $$RepositoriesTableFilterComposer
    extends Composer<_$NewerDatabaseException, $RepositoriesTable> {
  $$RepositoriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get password => $composableBuilder(
    column: $table.password,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rcloneConfig => $composableBuilder(
    column: $table.rcloneConfig,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get remoteName => $composableBuilder(
    column: $table.remoteName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get defaultCompression => $composableBuilder(
    column: $table.defaultCompression,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get connectionId => $composableBuilder(
    column: $table.connectionId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get excludeJson => $composableBuilder(
    column: $table.excludeJson,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RepositoriesTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $RepositoriesTable> {
  $$RepositoriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get password => $composableBuilder(
    column: $table.password,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rcloneConfig => $composableBuilder(
    column: $table.rcloneConfig,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get remoteName => $composableBuilder(
    column: $table.remoteName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get defaultCompression => $composableBuilder(
    column: $table.defaultCompression,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get connectionId => $composableBuilder(
    column: $table.connectionId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get excludeJson => $composableBuilder(
    column: $table.excludeJson,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RepositoriesTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $RepositoriesTable> {
  $$RepositoriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get path =>
      $composableBuilder(column: $table.path, builder: (column) => column);

  GeneratedColumn<String> get password =>
      $composableBuilder(column: $table.password, builder: (column) => column);

  GeneratedColumn<String> get rcloneConfig => $composableBuilder(
    column: $table.rcloneConfig,
    builder: (column) => column,
  );

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<String> get remoteName => $composableBuilder(
    column: $table.remoteName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get defaultCompression => $composableBuilder(
    column: $table.defaultCompression,
    builder: (column) => column,
  );

  GeneratedColumn<String> get connectionId => $composableBuilder(
    column: $table.connectionId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get excludeJson => $composableBuilder(
    column: $table.excludeJson,
    builder: (column) => column,
  );
}

class $$RepositoriesTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $RepositoriesTable,
          Repository,
          $$RepositoriesTableFilterComposer,
          $$RepositoriesTableOrderingComposer,
          $$RepositoriesTableAnnotationComposer,
          $$RepositoriesTableCreateCompanionBuilder,
          $$RepositoriesTableUpdateCompanionBuilder,
          (
            Repository,
            BaseReferences<
              _$NewerDatabaseException,
              $RepositoriesTable,
              Repository
            >,
          ),
          Repository,
          PrefetchHooks Function()
        > {
  $$RepositoriesTableTableManager(
    _$NewerDatabaseException db,
    $RepositoriesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RepositoriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RepositoriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RepositoriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> path = const Value.absent(),
                Value<String> password = const Value.absent(),
                Value<String?> rcloneConfig = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<String> remoteName = const Value.absent(),
                Value<String> defaultCompression = const Value.absent(),
                Value<String?> connectionId = const Value.absent(),
                Value<String> excludeJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RepositoriesCompanion(
                id: id,
                name: name,
                path: path,
                password: password,
                rcloneConfig: rcloneConfig,
                type: type,
                remoteName: remoteName,
                defaultCompression: defaultCompression,
                connectionId: connectionId,
                excludeJson: excludeJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String path,
                required String password,
                Value<String?> rcloneConfig = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<String> remoteName = const Value.absent(),
                Value<String> defaultCompression = const Value.absent(),
                Value<String?> connectionId = const Value.absent(),
                Value<String> excludeJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RepositoriesCompanion.insert(
                id: id,
                name: name,
                path: path,
                password: password,
                rcloneConfig: rcloneConfig,
                type: type,
                remoteName: remoteName,
                defaultCompression: defaultCompression,
                connectionId: connectionId,
                excludeJson: excludeJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RepositoriesTable, Repository>(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $RepositoriesTable,
                    Repository
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RepositoriesTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $RepositoriesTable,
      Repository,
      $$RepositoriesTableFilterComposer,
      $$RepositoriesTableOrderingComposer,
      $$RepositoriesTableAnnotationComposer,
      $$RepositoriesTableCreateCompanionBuilder,
      $$RepositoriesTableUpdateCompanionBuilder,
      (
        Repository,
        BaseReferences<
          _$NewerDatabaseException,
          $RepositoriesTable,
          Repository
        >,
      ),
      Repository,
      PrefetchHooks Function()
    >;
typedef $$AppPreferencesTableCreateCompanionBuilder =
    AppPreferencesCompanion Function({
      required String key,
      required String value,
      Value<int> rowid,
    });
typedef $$AppPreferencesTableUpdateCompanionBuilder =
    AppPreferencesCompanion Function({
      Value<String> key,
      Value<String> value,
      Value<int> rowid,
    });

class $$AppPreferencesTableFilterComposer
    extends Composer<_$NewerDatabaseException, $AppPreferencesTable> {
  $$AppPreferencesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AppPreferencesTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $AppPreferencesTable> {
  $$AppPreferencesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AppPreferencesTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $AppPreferencesTable> {
  $$AppPreferencesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$AppPreferencesTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $AppPreferencesTable,
          AppPreference,
          $$AppPreferencesTableFilterComposer,
          $$AppPreferencesTableOrderingComposer,
          $$AppPreferencesTableAnnotationComposer,
          $$AppPreferencesTableCreateCompanionBuilder,
          $$AppPreferencesTableUpdateCompanionBuilder,
          (
            AppPreference,
            BaseReferences<
              _$NewerDatabaseException,
              $AppPreferencesTable,
              AppPreference
            >,
          ),
          AppPreference,
          PrefetchHooks Function()
        > {
  $$AppPreferencesTableTableManager(
    _$NewerDatabaseException db,
    $AppPreferencesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AppPreferencesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AppPreferencesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AppPreferencesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => AppPreferencesCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String key,
                required String value,
                Value<int> rowid = const Value.absent(),
              }) => AppPreferencesCompanion.insert(
                key: key,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AppPreferencesTable, AppPreference>(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $AppPreferencesTable,
                    AppPreference
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AppPreferencesTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $AppPreferencesTable,
      AppPreference,
      $$AppPreferencesTableFilterComposer,
      $$AppPreferencesTableOrderingComposer,
      $$AppPreferencesTableAnnotationComposer,
      $$AppPreferencesTableCreateCompanionBuilder,
      $$AppPreferencesTableUpdateCompanionBuilder,
      (
        AppPreference,
        BaseReferences<
          _$NewerDatabaseException,
          $AppPreferencesTable,
          AppPreference
        >,
      ),
      AppPreference,
      PrefetchHooks Function()
    >;
typedef $$SyncSessionsTableCreateCompanionBuilder =
    SyncSessionsCompanion Function({
      Value<int> id,
      required String serverUrl,
      Value<String?> token,
      Value<String?> userId,
      Value<String?> email,
      Value<int?> expiresAt,
    });
typedef $$SyncSessionsTableUpdateCompanionBuilder =
    SyncSessionsCompanion Function({
      Value<int> id,
      Value<String> serverUrl,
      Value<String?> token,
      Value<String?> userId,
      Value<String?> email,
      Value<int?> expiresAt,
    });

class $$SyncSessionsTableFilterComposer
    extends Composer<_$NewerDatabaseException, $SyncSessionsTable> {
  $$SyncSessionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get serverUrl => $composableBuilder(
    column: $table.serverUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get token => $composableBuilder(
    column: $table.token,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get email => $composableBuilder(
    column: $table.email,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get expiresAt => $composableBuilder(
    column: $table.expiresAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncSessionsTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $SyncSessionsTable> {
  $$SyncSessionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get serverUrl => $composableBuilder(
    column: $table.serverUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get token => $composableBuilder(
    column: $table.token,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get email => $composableBuilder(
    column: $table.email,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get expiresAt => $composableBuilder(
    column: $table.expiresAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncSessionsTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $SyncSessionsTable> {
  $$SyncSessionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get serverUrl =>
      $composableBuilder(column: $table.serverUrl, builder: (column) => column);

  GeneratedColumn<String> get token =>
      $composableBuilder(column: $table.token, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get email =>
      $composableBuilder(column: $table.email, builder: (column) => column);

  GeneratedColumn<int> get expiresAt =>
      $composableBuilder(column: $table.expiresAt, builder: (column) => column);
}

class $$SyncSessionsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $SyncSessionsTable,
          SyncSession,
          $$SyncSessionsTableFilterComposer,
          $$SyncSessionsTableOrderingComposer,
          $$SyncSessionsTableAnnotationComposer,
          $$SyncSessionsTableCreateCompanionBuilder,
          $$SyncSessionsTableUpdateCompanionBuilder,
          (
            SyncSession,
            BaseReferences<
              _$NewerDatabaseException,
              $SyncSessionsTable,
              SyncSession
            >,
          ),
          SyncSession,
          PrefetchHooks Function()
        > {
  $$SyncSessionsTableTableManager(
    _$NewerDatabaseException db,
    $SyncSessionsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncSessionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncSessionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncSessionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> serverUrl = const Value.absent(),
                Value<String?> token = const Value.absent(),
                Value<String?> userId = const Value.absent(),
                Value<String?> email = const Value.absent(),
                Value<int?> expiresAt = const Value.absent(),
              }) => SyncSessionsCompanion(
                id: id,
                serverUrl: serverUrl,
                token: token,
                userId: userId,
                email: email,
                expiresAt: expiresAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String serverUrl,
                Value<String?> token = const Value.absent(),
                Value<String?> userId = const Value.absent(),
                Value<String?> email = const Value.absent(),
                Value<int?> expiresAt = const Value.absent(),
              }) => SyncSessionsCompanion.insert(
                id: id,
                serverUrl: serverUrl,
                token: token,
                userId: userId,
                email: email,
                expiresAt: expiresAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncSessionsTable, SyncSession>(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $SyncSessionsTable,
                    SyncSession
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncSessionsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $SyncSessionsTable,
      SyncSession,
      $$SyncSessionsTableFilterComposer,
      $$SyncSessionsTableOrderingComposer,
      $$SyncSessionsTableAnnotationComposer,
      $$SyncSessionsTableCreateCompanionBuilder,
      $$SyncSessionsTableUpdateCompanionBuilder,
      (
        SyncSession,
        BaseReferences<
          _$NewerDatabaseException,
          $SyncSessionsTable,
          SyncSession
        >,
      ),
      SyncSession,
      PrefetchHooks Function()
    >;
typedef $$RepositorySnapshotRecordsTableCreateCompanionBuilder =
    RepositorySnapshotRecordsCompanion Function({
      required String repositoryId,
      required String snapshotIdsFingerprint,
      required String summariesJson,
      required String statsJson,
      required int lastFetchedAt,
      required int lastValidatedAt,
      Value<int> rowid,
    });
typedef $$RepositorySnapshotRecordsTableUpdateCompanionBuilder =
    RepositorySnapshotRecordsCompanion Function({
      Value<String> repositoryId,
      Value<String> snapshotIdsFingerprint,
      Value<String> summariesJson,
      Value<String> statsJson,
      Value<int> lastFetchedAt,
      Value<int> lastValidatedAt,
      Value<int> rowid,
    });

class $$RepositorySnapshotRecordsTableFilterComposer
    extends
        Composer<_$NewerDatabaseException, $RepositorySnapshotRecordsTable> {
  $$RepositorySnapshotRecordsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get snapshotIdsFingerprint => $composableBuilder(
    column: $table.snapshotIdsFingerprint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summariesJson => $composableBuilder(
    column: $table.summariesJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get statsJson => $composableBuilder(
    column: $table.statsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastValidatedAt => $composableBuilder(
    column: $table.lastValidatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RepositorySnapshotRecordsTableOrderingComposer
    extends
        Composer<_$NewerDatabaseException, $RepositorySnapshotRecordsTable> {
  $$RepositorySnapshotRecordsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get snapshotIdsFingerprint => $composableBuilder(
    column: $table.snapshotIdsFingerprint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summariesJson => $composableBuilder(
    column: $table.summariesJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get statsJson => $composableBuilder(
    column: $table.statsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastValidatedAt => $composableBuilder(
    column: $table.lastValidatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RepositorySnapshotRecordsTableAnnotationComposer
    extends
        Composer<_$NewerDatabaseException, $RepositorySnapshotRecordsTable> {
  $$RepositorySnapshotRecordsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get snapshotIdsFingerprint => $composableBuilder(
    column: $table.snapshotIdsFingerprint,
    builder: (column) => column,
  );

  GeneratedColumn<String> get summariesJson => $composableBuilder(
    column: $table.summariesJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get statsJson =>
      $composableBuilder(column: $table.statsJson, builder: (column) => column);

  GeneratedColumn<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get lastValidatedAt => $composableBuilder(
    column: $table.lastValidatedAt,
    builder: (column) => column,
  );
}

class $$RepositorySnapshotRecordsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $RepositorySnapshotRecordsTable,
          RepositorySnapshotRecord,
          $$RepositorySnapshotRecordsTableFilterComposer,
          $$RepositorySnapshotRecordsTableOrderingComposer,
          $$RepositorySnapshotRecordsTableAnnotationComposer,
          $$RepositorySnapshotRecordsTableCreateCompanionBuilder,
          $$RepositorySnapshotRecordsTableUpdateCompanionBuilder,
          (
            RepositorySnapshotRecord,
            BaseReferences<
              _$NewerDatabaseException,
              $RepositorySnapshotRecordsTable,
              RepositorySnapshotRecord
            >,
          ),
          RepositorySnapshotRecord,
          PrefetchHooks Function()
        > {
  $$RepositorySnapshotRecordsTableTableManager(
    _$NewerDatabaseException db,
    $RepositorySnapshotRecordsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RepositorySnapshotRecordsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$RepositorySnapshotRecordsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$RepositorySnapshotRecordsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> repositoryId = const Value.absent(),
                Value<String> snapshotIdsFingerprint = const Value.absent(),
                Value<String> summariesJson = const Value.absent(),
                Value<String> statsJson = const Value.absent(),
                Value<int> lastFetchedAt = const Value.absent(),
                Value<int> lastValidatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RepositorySnapshotRecordsCompanion(
                repositoryId: repositoryId,
                snapshotIdsFingerprint: snapshotIdsFingerprint,
                summariesJson: summariesJson,
                statsJson: statsJson,
                lastFetchedAt: lastFetchedAt,
                lastValidatedAt: lastValidatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String repositoryId,
                required String snapshotIdsFingerprint,
                required String summariesJson,
                required String statsJson,
                required int lastFetchedAt,
                required int lastValidatedAt,
                Value<int> rowid = const Value.absent(),
              }) => RepositorySnapshotRecordsCompanion.insert(
                repositoryId: repositoryId,
                snapshotIdsFingerprint: snapshotIdsFingerprint,
                summariesJson: summariesJson,
                statsJson: statsJson,
                lastFetchedAt: lastFetchedAt,
                lastValidatedAt: lastValidatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $RepositorySnapshotRecordsTable,
                    RepositorySnapshotRecord
                  >(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $RepositorySnapshotRecordsTable,
                    RepositorySnapshotRecord
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RepositorySnapshotRecordsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $RepositorySnapshotRecordsTable,
      RepositorySnapshotRecord,
      $$RepositorySnapshotRecordsTableFilterComposer,
      $$RepositorySnapshotRecordsTableOrderingComposer,
      $$RepositorySnapshotRecordsTableAnnotationComposer,
      $$RepositorySnapshotRecordsTableCreateCompanionBuilder,
      $$RepositorySnapshotRecordsTableUpdateCompanionBuilder,
      (
        RepositorySnapshotRecord,
        BaseReferences<
          _$NewerDatabaseException,
          $RepositorySnapshotRecordsTable,
          RepositorySnapshotRecord
        >,
      ),
      RepositorySnapshotRecord,
      PrefetchHooks Function()
    >;
typedef $$SnapshotDirectoryRecordsTableCreateCompanionBuilder =
    SnapshotDirectoryRecordsCompanion Function({
      required String repositoryId,
      required String snapshotId,
      required String path,
      Value<String?> treeId,
      required String entriesJson,
      required int lastFetchedAt,
      Value<int> rowid,
    });
typedef $$SnapshotDirectoryRecordsTableUpdateCompanionBuilder =
    SnapshotDirectoryRecordsCompanion Function({
      Value<String> repositoryId,
      Value<String> snapshotId,
      Value<String> path,
      Value<String?> treeId,
      Value<String> entriesJson,
      Value<int> lastFetchedAt,
      Value<int> rowid,
    });

class $$SnapshotDirectoryRecordsTableFilterComposer
    extends Composer<_$NewerDatabaseException, $SnapshotDirectoryRecordsTable> {
  $$SnapshotDirectoryRecordsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get snapshotId => $composableBuilder(
    column: $table.snapshotId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get treeId => $composableBuilder(
    column: $table.treeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get entriesJson => $composableBuilder(
    column: $table.entriesJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SnapshotDirectoryRecordsTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $SnapshotDirectoryRecordsTable> {
  $$SnapshotDirectoryRecordsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get snapshotId => $composableBuilder(
    column: $table.snapshotId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get treeId => $composableBuilder(
    column: $table.treeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get entriesJson => $composableBuilder(
    column: $table.entriesJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SnapshotDirectoryRecordsTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $SnapshotDirectoryRecordsTable> {
  $$SnapshotDirectoryRecordsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get snapshotId => $composableBuilder(
    column: $table.snapshotId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get path =>
      $composableBuilder(column: $table.path, builder: (column) => column);

  GeneratedColumn<String> get treeId =>
      $composableBuilder(column: $table.treeId, builder: (column) => column);

  GeneratedColumn<String> get entriesJson => $composableBuilder(
    column: $table.entriesJson,
    builder: (column) => column,
  );

  GeneratedColumn<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => column,
  );
}

class $$SnapshotDirectoryRecordsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $SnapshotDirectoryRecordsTable,
          SnapshotDirectoryRecord,
          $$SnapshotDirectoryRecordsTableFilterComposer,
          $$SnapshotDirectoryRecordsTableOrderingComposer,
          $$SnapshotDirectoryRecordsTableAnnotationComposer,
          $$SnapshotDirectoryRecordsTableCreateCompanionBuilder,
          $$SnapshotDirectoryRecordsTableUpdateCompanionBuilder,
          (
            SnapshotDirectoryRecord,
            BaseReferences<
              _$NewerDatabaseException,
              $SnapshotDirectoryRecordsTable,
              SnapshotDirectoryRecord
            >,
          ),
          SnapshotDirectoryRecord,
          PrefetchHooks Function()
        > {
  $$SnapshotDirectoryRecordsTableTableManager(
    _$NewerDatabaseException db,
    $SnapshotDirectoryRecordsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SnapshotDirectoryRecordsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$SnapshotDirectoryRecordsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$SnapshotDirectoryRecordsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> repositoryId = const Value.absent(),
                Value<String> snapshotId = const Value.absent(),
                Value<String> path = const Value.absent(),
                Value<String?> treeId = const Value.absent(),
                Value<String> entriesJson = const Value.absent(),
                Value<int> lastFetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SnapshotDirectoryRecordsCompanion(
                repositoryId: repositoryId,
                snapshotId: snapshotId,
                path: path,
                treeId: treeId,
                entriesJson: entriesJson,
                lastFetchedAt: lastFetchedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String repositoryId,
                required String snapshotId,
                required String path,
                Value<String?> treeId = const Value.absent(),
                required String entriesJson,
                required int lastFetchedAt,
                Value<int> rowid = const Value.absent(),
              }) => SnapshotDirectoryRecordsCompanion.insert(
                repositoryId: repositoryId,
                snapshotId: snapshotId,
                path: path,
                treeId: treeId,
                entriesJson: entriesJson,
                lastFetchedAt: lastFetchedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $SnapshotDirectoryRecordsTable,
                    SnapshotDirectoryRecord
                  >(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $SnapshotDirectoryRecordsTable,
                    SnapshotDirectoryRecord
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SnapshotDirectoryRecordsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $SnapshotDirectoryRecordsTable,
      SnapshotDirectoryRecord,
      $$SnapshotDirectoryRecordsTableFilterComposer,
      $$SnapshotDirectoryRecordsTableOrderingComposer,
      $$SnapshotDirectoryRecordsTableAnnotationComposer,
      $$SnapshotDirectoryRecordsTableCreateCompanionBuilder,
      $$SnapshotDirectoryRecordsTableUpdateCompanionBuilder,
      (
        SnapshotDirectoryRecord,
        BaseReferences<
          _$NewerDatabaseException,
          $SnapshotDirectoryRecordsTable,
          SnapshotDirectoryRecord
        >,
      ),
      SnapshotDirectoryRecord,
      PrefetchHooks Function()
    >;
typedef $$SnapshotDirectoryTreesTableCreateCompanionBuilder =
    SnapshotDirectoryTreesCompanion Function({
      required String repositoryId,
      required String treeId,
      required String entriesJson,
      required int lastFetchedAt,
      Value<int> rowid,
    });
typedef $$SnapshotDirectoryTreesTableUpdateCompanionBuilder =
    SnapshotDirectoryTreesCompanion Function({
      Value<String> repositoryId,
      Value<String> treeId,
      Value<String> entriesJson,
      Value<int> lastFetchedAt,
      Value<int> rowid,
    });

class $$SnapshotDirectoryTreesTableFilterComposer
    extends Composer<_$NewerDatabaseException, $SnapshotDirectoryTreesTable> {
  $$SnapshotDirectoryTreesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get treeId => $composableBuilder(
    column: $table.treeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get entriesJson => $composableBuilder(
    column: $table.entriesJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SnapshotDirectoryTreesTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $SnapshotDirectoryTreesTable> {
  $$SnapshotDirectoryTreesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get treeId => $composableBuilder(
    column: $table.treeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get entriesJson => $composableBuilder(
    column: $table.entriesJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SnapshotDirectoryTreesTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $SnapshotDirectoryTreesTable> {
  $$SnapshotDirectoryTreesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get treeId =>
      $composableBuilder(column: $table.treeId, builder: (column) => column);

  GeneratedColumn<String> get entriesJson => $composableBuilder(
    column: $table.entriesJson,
    builder: (column) => column,
  );

  GeneratedColumn<int> get lastFetchedAt => $composableBuilder(
    column: $table.lastFetchedAt,
    builder: (column) => column,
  );
}

class $$SnapshotDirectoryTreesTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $SnapshotDirectoryTreesTable,
          SnapshotDirectoryTree,
          $$SnapshotDirectoryTreesTableFilterComposer,
          $$SnapshotDirectoryTreesTableOrderingComposer,
          $$SnapshotDirectoryTreesTableAnnotationComposer,
          $$SnapshotDirectoryTreesTableCreateCompanionBuilder,
          $$SnapshotDirectoryTreesTableUpdateCompanionBuilder,
          (
            SnapshotDirectoryTree,
            BaseReferences<
              _$NewerDatabaseException,
              $SnapshotDirectoryTreesTable,
              SnapshotDirectoryTree
            >,
          ),
          SnapshotDirectoryTree,
          PrefetchHooks Function()
        > {
  $$SnapshotDirectoryTreesTableTableManager(
    _$NewerDatabaseException db,
    $SnapshotDirectoryTreesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SnapshotDirectoryTreesTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$SnapshotDirectoryTreesTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$SnapshotDirectoryTreesTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> repositoryId = const Value.absent(),
                Value<String> treeId = const Value.absent(),
                Value<String> entriesJson = const Value.absent(),
                Value<int> lastFetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SnapshotDirectoryTreesCompanion(
                repositoryId: repositoryId,
                treeId: treeId,
                entriesJson: entriesJson,
                lastFetchedAt: lastFetchedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String repositoryId,
                required String treeId,
                required String entriesJson,
                required int lastFetchedAt,
                Value<int> rowid = const Value.absent(),
              }) => SnapshotDirectoryTreesCompanion.insert(
                repositoryId: repositoryId,
                treeId: treeId,
                entriesJson: entriesJson,
                lastFetchedAt: lastFetchedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $SnapshotDirectoryTreesTable,
                    SnapshotDirectoryTree
                  >(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $SnapshotDirectoryTreesTable,
                    SnapshotDirectoryTree
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SnapshotDirectoryTreesTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $SnapshotDirectoryTreesTable,
      SnapshotDirectoryTree,
      $$SnapshotDirectoryTreesTableFilterComposer,
      $$SnapshotDirectoryTreesTableOrderingComposer,
      $$SnapshotDirectoryTreesTableAnnotationComposer,
      $$SnapshotDirectoryTreesTableCreateCompanionBuilder,
      $$SnapshotDirectoryTreesTableUpdateCompanionBuilder,
      (
        SnapshotDirectoryTree,
        BaseReferences<
          _$NewerDatabaseException,
          $SnapshotDirectoryTreesTable,
          SnapshotDirectoryTree
        >,
      ),
      SnapshotDirectoryTree,
      PrefetchHooks Function()
    >;
typedef $$RepositoryStatsRecordsTableCreateCompanionBuilder =
    RepositoryStatsRecordsCompanion Function({
      required String repositoryId,
      Value<int> totalSizeBytes,
      Value<int> totalFileCount,
      Value<int> totalBlobCount,
      Value<int> snapshotsCount,
      Value<int> totalUncompressedSizeBytes,
      Value<double> compressionSpaceSaving,
      Value<double> compressionRatio,
      required int fetchedAt,
      Value<int> rowid,
    });
typedef $$RepositoryStatsRecordsTableUpdateCompanionBuilder =
    RepositoryStatsRecordsCompanion Function({
      Value<String> repositoryId,
      Value<int> totalSizeBytes,
      Value<int> totalFileCount,
      Value<int> totalBlobCount,
      Value<int> snapshotsCount,
      Value<int> totalUncompressedSizeBytes,
      Value<double> compressionSpaceSaving,
      Value<double> compressionRatio,
      Value<int> fetchedAt,
      Value<int> rowid,
    });

class $$RepositoryStatsRecordsTableFilterComposer
    extends Composer<_$NewerDatabaseException, $RepositoryStatsRecordsTable> {
  $$RepositoryStatsRecordsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get totalSizeBytes => $composableBuilder(
    column: $table.totalSizeBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get totalFileCount => $composableBuilder(
    column: $table.totalFileCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get totalBlobCount => $composableBuilder(
    column: $table.totalBlobCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get snapshotsCount => $composableBuilder(
    column: $table.snapshotsCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get totalUncompressedSizeBytes => $composableBuilder(
    column: $table.totalUncompressedSizeBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get compressionSpaceSaving => $composableBuilder(
    column: $table.compressionSpaceSaving,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get compressionRatio => $composableBuilder(
    column: $table.compressionRatio,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RepositoryStatsRecordsTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $RepositoryStatsRecordsTable> {
  $$RepositoryStatsRecordsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get totalSizeBytes => $composableBuilder(
    column: $table.totalSizeBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get totalFileCount => $composableBuilder(
    column: $table.totalFileCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get totalBlobCount => $composableBuilder(
    column: $table.totalBlobCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get snapshotsCount => $composableBuilder(
    column: $table.snapshotsCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get totalUncompressedSizeBytes => $composableBuilder(
    column: $table.totalUncompressedSizeBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get compressionSpaceSaving => $composableBuilder(
    column: $table.compressionSpaceSaving,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get compressionRatio => $composableBuilder(
    column: $table.compressionRatio,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RepositoryStatsRecordsTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $RepositoryStatsRecordsTable> {
  $$RepositoryStatsRecordsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get totalSizeBytes => $composableBuilder(
    column: $table.totalSizeBytes,
    builder: (column) => column,
  );

  GeneratedColumn<int> get totalFileCount => $composableBuilder(
    column: $table.totalFileCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get totalBlobCount => $composableBuilder(
    column: $table.totalBlobCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get snapshotsCount => $composableBuilder(
    column: $table.snapshotsCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get totalUncompressedSizeBytes => $composableBuilder(
    column: $table.totalUncompressedSizeBytes,
    builder: (column) => column,
  );

  GeneratedColumn<double> get compressionSpaceSaving => $composableBuilder(
    column: $table.compressionSpaceSaving,
    builder: (column) => column,
  );

  GeneratedColumn<double> get compressionRatio => $composableBuilder(
    column: $table.compressionRatio,
    builder: (column) => column,
  );

  GeneratedColumn<int> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => column);
}

class $$RepositoryStatsRecordsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $RepositoryStatsRecordsTable,
          RepositoryStatsRecord,
          $$RepositoryStatsRecordsTableFilterComposer,
          $$RepositoryStatsRecordsTableOrderingComposer,
          $$RepositoryStatsRecordsTableAnnotationComposer,
          $$RepositoryStatsRecordsTableCreateCompanionBuilder,
          $$RepositoryStatsRecordsTableUpdateCompanionBuilder,
          (
            RepositoryStatsRecord,
            BaseReferences<
              _$NewerDatabaseException,
              $RepositoryStatsRecordsTable,
              RepositoryStatsRecord
            >,
          ),
          RepositoryStatsRecord,
          PrefetchHooks Function()
        > {
  $$RepositoryStatsRecordsTableTableManager(
    _$NewerDatabaseException db,
    $RepositoryStatsRecordsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RepositoryStatsRecordsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$RepositoryStatsRecordsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$RepositoryStatsRecordsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> repositoryId = const Value.absent(),
                Value<int> totalSizeBytes = const Value.absent(),
                Value<int> totalFileCount = const Value.absent(),
                Value<int> totalBlobCount = const Value.absent(),
                Value<int> snapshotsCount = const Value.absent(),
                Value<int> totalUncompressedSizeBytes = const Value.absent(),
                Value<double> compressionSpaceSaving = const Value.absent(),
                Value<double> compressionRatio = const Value.absent(),
                Value<int> fetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RepositoryStatsRecordsCompanion(
                repositoryId: repositoryId,
                totalSizeBytes: totalSizeBytes,
                totalFileCount: totalFileCount,
                totalBlobCount: totalBlobCount,
                snapshotsCount: snapshotsCount,
                totalUncompressedSizeBytes: totalUncompressedSizeBytes,
                compressionSpaceSaving: compressionSpaceSaving,
                compressionRatio: compressionRatio,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String repositoryId,
                Value<int> totalSizeBytes = const Value.absent(),
                Value<int> totalFileCount = const Value.absent(),
                Value<int> totalBlobCount = const Value.absent(),
                Value<int> snapshotsCount = const Value.absent(),
                Value<int> totalUncompressedSizeBytes = const Value.absent(),
                Value<double> compressionSpaceSaving = const Value.absent(),
                Value<double> compressionRatio = const Value.absent(),
                required int fetchedAt,
                Value<int> rowid = const Value.absent(),
              }) => RepositoryStatsRecordsCompanion.insert(
                repositoryId: repositoryId,
                totalSizeBytes: totalSizeBytes,
                totalFileCount: totalFileCount,
                totalBlobCount: totalBlobCount,
                snapshotsCount: snapshotsCount,
                totalUncompressedSizeBytes: totalUncompressedSizeBytes,
                compressionSpaceSaving: compressionSpaceSaving,
                compressionRatio: compressionRatio,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $RepositoryStatsRecordsTable,
                    RepositoryStatsRecord
                  >(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $RepositoryStatsRecordsTable,
                    RepositoryStatsRecord
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RepositoryStatsRecordsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $RepositoryStatsRecordsTable,
      RepositoryStatsRecord,
      $$RepositoryStatsRecordsTableFilterComposer,
      $$RepositoryStatsRecordsTableOrderingComposer,
      $$RepositoryStatsRecordsTableAnnotationComposer,
      $$RepositoryStatsRecordsTableCreateCompanionBuilder,
      $$RepositoryStatsRecordsTableUpdateCompanionBuilder,
      (
        RepositoryStatsRecord,
        BaseReferences<
          _$NewerDatabaseException,
          $RepositoryStatsRecordsTable,
          RepositoryStatsRecord
        >,
      ),
      RepositoryStatsRecord,
      PrefetchHooks Function()
    >;
typedef $$SyncJobsTableCreateCompanionBuilder = SyncJobsCompanion Function({
  required String id,
  required String repositoryId,
  Value<String> syncMode,
  Value<String> triggerType,
  Value<String> status,
  Value<double> progress,
  Value<int> filesChecked,
  Value<int> filesChanged,
  Value<int> bytesTransferred,
  Value<String?> snapshotId,
  Value<String?> errorMessage,
  Value<int> retryCount,
  Value<int?> startedAt,
  Value<int?> finishedAt,
  required int createdAt,
  Value<String?> skippedJson,
  Value<int> rowid,
});
typedef $$SyncJobsTableUpdateCompanionBuilder = SyncJobsCompanion Function({
  Value<String> id,
  Value<String> repositoryId,
  Value<String> syncMode,
  Value<String> triggerType,
  Value<String> status,
  Value<double> progress,
  Value<int> filesChecked,
  Value<int> filesChanged,
  Value<int> bytesTransferred,
  Value<String?> snapshotId,
  Value<String?> errorMessage,
  Value<int> retryCount,
  Value<int?> startedAt,
  Value<int?> finishedAt,
  Value<int> createdAt,
  Value<String?> skippedJson,
  Value<int> rowid,
});

class $$SyncJobsTableFilterComposer
    extends Composer<_$NewerDatabaseException, $SyncJobsTable> {
  $$SyncJobsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get syncMode => $composableBuilder(
    column: $table.syncMode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get triggerType => $composableBuilder(
    column: $table.triggerType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get progress => $composableBuilder(
    column: $table.progress,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get filesChecked => $composableBuilder(
    column: $table.filesChecked,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get filesChanged => $composableBuilder(
    column: $table.filesChanged,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bytesTransferred => $composableBuilder(
    column: $table.bytesTransferred,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get snapshotId => $composableBuilder(
    column: $table.snapshotId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get retryCount => $composableBuilder(
    column: $table.retryCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get skippedJson => $composableBuilder(
    column: $table.skippedJson,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncJobsTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $SyncJobsTable> {
  $$SyncJobsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get syncMode => $composableBuilder(
    column: $table.syncMode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get triggerType => $composableBuilder(
    column: $table.triggerType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get progress => $composableBuilder(
    column: $table.progress,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get filesChecked => $composableBuilder(
    column: $table.filesChecked,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get filesChanged => $composableBuilder(
    column: $table.filesChanged,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bytesTransferred => $composableBuilder(
    column: $table.bytesTransferred,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get snapshotId => $composableBuilder(
    column: $table.snapshotId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get retryCount => $composableBuilder(
    column: $table.retryCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get skippedJson => $composableBuilder(
    column: $table.skippedJson,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncJobsTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $SyncJobsTable> {
  $$SyncJobsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get syncMode =>
      $composableBuilder(column: $table.syncMode, builder: (column) => column);

  GeneratedColumn<String> get triggerType => $composableBuilder(
    column: $table.triggerType,
    builder: (column) => column,
  );

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<double> get progress =>
      $composableBuilder(column: $table.progress, builder: (column) => column);

  GeneratedColumn<int> get filesChecked => $composableBuilder(
    column: $table.filesChecked,
    builder: (column) => column,
  );

  GeneratedColumn<int> get filesChanged => $composableBuilder(
    column: $table.filesChanged,
    builder: (column) => column,
  );

  GeneratedColumn<int> get bytesTransferred => $composableBuilder(
    column: $table.bytesTransferred,
    builder: (column) => column,
  );

  GeneratedColumn<String> get snapshotId => $composableBuilder(
    column: $table.snapshotId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => column,
  );

  GeneratedColumn<int> get retryCount => $composableBuilder(
    column: $table.retryCount,
    builder: (column) => column,
  );

  GeneratedColumn<int> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<String> get skippedJson => $composableBuilder(
    column: $table.skippedJson,
    builder: (column) => column,
  );
}

class $$SyncJobsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $SyncJobsTable,
          SyncJob,
          $$SyncJobsTableFilterComposer,
          $$SyncJobsTableOrderingComposer,
          $$SyncJobsTableAnnotationComposer,
          $$SyncJobsTableCreateCompanionBuilder,
          $$SyncJobsTableUpdateCompanionBuilder,
          (
            SyncJob,
            BaseReferences<_$NewerDatabaseException, $SyncJobsTable, SyncJob>,
          ),
          SyncJob,
          PrefetchHooks Function()
        > {
  $$SyncJobsTableTableManager(_$NewerDatabaseException db, $SyncJobsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncJobsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncJobsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncJobsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> repositoryId = const Value.absent(),
                Value<String> syncMode = const Value.absent(),
                Value<String> triggerType = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<double> progress = const Value.absent(),
                Value<int> filesChecked = const Value.absent(),
                Value<int> filesChanged = const Value.absent(),
                Value<int> bytesTransferred = const Value.absent(),
                Value<String?> snapshotId = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<int> retryCount = const Value.absent(),
                Value<int?> startedAt = const Value.absent(),
                Value<int?> finishedAt = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<String?> skippedJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncJobsCompanion(
                id: id,
                repositoryId: repositoryId,
                syncMode: syncMode,
                triggerType: triggerType,
                status: status,
                progress: progress,
                filesChecked: filesChecked,
                filesChanged: filesChanged,
                bytesTransferred: bytesTransferred,
                snapshotId: snapshotId,
                errorMessage: errorMessage,
                retryCount: retryCount,
                startedAt: startedAt,
                finishedAt: finishedAt,
                createdAt: createdAt,
                skippedJson: skippedJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String repositoryId,
                Value<String> syncMode = const Value.absent(),
                Value<String> triggerType = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<double> progress = const Value.absent(),
                Value<int> filesChecked = const Value.absent(),
                Value<int> filesChanged = const Value.absent(),
                Value<int> bytesTransferred = const Value.absent(),
                Value<String?> snapshotId = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<int> retryCount = const Value.absent(),
                Value<int?> startedAt = const Value.absent(),
                Value<int?> finishedAt = const Value.absent(),
                required int createdAt,
                Value<String?> skippedJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncJobsCompanion.insert(
                id: id,
                repositoryId: repositoryId,
                syncMode: syncMode,
                triggerType: triggerType,
                status: status,
                progress: progress,
                filesChecked: filesChecked,
                filesChanged: filesChanged,
                bytesTransferred: bytesTransferred,
                snapshotId: snapshotId,
                errorMessage: errorMessage,
                retryCount: retryCount,
                startedAt: startedAt,
                finishedAt: finishedAt,
                createdAt: createdAt,
                skippedJson: skippedJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncJobsTable, SyncJob>(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $SyncJobsTable,
                    SyncJob
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncJobsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $SyncJobsTable,
      SyncJob,
      $$SyncJobsTableFilterComposer,
      $$SyncJobsTableOrderingComposer,
      $$SyncJobsTableAnnotationComposer,
      $$SyncJobsTableCreateCompanionBuilder,
      $$SyncJobsTableUpdateCompanionBuilder,
      (
        SyncJob,
        BaseReferences<_$NewerDatabaseException, $SyncJobsTable, SyncJob>,
      ),
      SyncJob,
      PrefetchHooks Function()
    >;
typedef $$ConnectionsTableCreateCompanionBuilder =
    ConnectionsCompanion Function({
      required String id,
      required String provider,
      required String displayName,
      required String rcloneConfig,
      Value<String?> refreshToken,
      Value<int?> tokenExpiresAt,
      required int createdAt,
      required int updatedAt,
      Value<int> rowid,
    });
typedef $$ConnectionsTableUpdateCompanionBuilder =
    ConnectionsCompanion Function({
      Value<String> id,
      Value<String> provider,
      Value<String> displayName,
      Value<String> rcloneConfig,
      Value<String?> refreshToken,
      Value<int?> tokenExpiresAt,
      Value<int> createdAt,
      Value<int> updatedAt,
      Value<int> rowid,
    });

class $$ConnectionsTableFilterComposer
    extends Composer<_$NewerDatabaseException, $ConnectionsTable> {
  $$ConnectionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get provider => $composableBuilder(
    column: $table.provider,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rcloneConfig => $composableBuilder(
    column: $table.rcloneConfig,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get refreshToken => $composableBuilder(
    column: $table.refreshToken,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get tokenExpiresAt => $composableBuilder(
    column: $table.tokenExpiresAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ConnectionsTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $ConnectionsTable> {
  $$ConnectionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get provider => $composableBuilder(
    column: $table.provider,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rcloneConfig => $composableBuilder(
    column: $table.rcloneConfig,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get refreshToken => $composableBuilder(
    column: $table.refreshToken,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get tokenExpiresAt => $composableBuilder(
    column: $table.tokenExpiresAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ConnectionsTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $ConnectionsTable> {
  $$ConnectionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get provider =>
      $composableBuilder(column: $table.provider, builder: (column) => column);

  GeneratedColumn<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get rcloneConfig => $composableBuilder(
    column: $table.rcloneConfig,
    builder: (column) => column,
  );

  GeneratedColumn<String> get refreshToken => $composableBuilder(
    column: $table.refreshToken,
    builder: (column) => column,
  );

  GeneratedColumn<int> get tokenExpiresAt => $composableBuilder(
    column: $table.tokenExpiresAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ConnectionsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $ConnectionsTable,
          Connection,
          $$ConnectionsTableFilterComposer,
          $$ConnectionsTableOrderingComposer,
          $$ConnectionsTableAnnotationComposer,
          $$ConnectionsTableCreateCompanionBuilder,
          $$ConnectionsTableUpdateCompanionBuilder,
          (
            Connection,
            BaseReferences<
              _$NewerDatabaseException,
              $ConnectionsTable,
              Connection
            >,
          ),
          Connection,
          PrefetchHooks Function()
        > {
  $$ConnectionsTableTableManager(
    _$NewerDatabaseException db,
    $ConnectionsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ConnectionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ConnectionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ConnectionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> provider = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<String> rcloneConfig = const Value.absent(),
                Value<String?> refreshToken = const Value.absent(),
                Value<int?> tokenExpiresAt = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ConnectionsCompanion(
                id: id,
                provider: provider,
                displayName: displayName,
                rcloneConfig: rcloneConfig,
                refreshToken: refreshToken,
                tokenExpiresAt: tokenExpiresAt,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String provider,
                required String displayName,
                required String rcloneConfig,
                Value<String?> refreshToken = const Value.absent(),
                Value<int?> tokenExpiresAt = const Value.absent(),
                required int createdAt,
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => ConnectionsCompanion.insert(
                id: id,
                provider: provider,
                displayName: displayName,
                rcloneConfig: rcloneConfig,
                refreshToken: refreshToken,
                tokenExpiresAt: tokenExpiresAt,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ConnectionsTable, Connection>(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $ConnectionsTable,
                    Connection
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ConnectionsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $ConnectionsTable,
      Connection,
      $$ConnectionsTableFilterComposer,
      $$ConnectionsTableOrderingComposer,
      $$ConnectionsTableAnnotationComposer,
      $$ConnectionsTableCreateCompanionBuilder,
      $$ConnectionsTableUpdateCompanionBuilder,
      (
        Connection,
        BaseReferences<_$NewerDatabaseException, $ConnectionsTable, Connection>,
      ),
      Connection,
      PrefetchHooks Function()
    >;
typedef $$SyncPairsTableCreateCompanionBuilder = SyncPairsCompanion Function({
  required String id,
  required String repositoryId,
  required String name,
  Value<String> sourcesJson,
  Value<String> destinationsJson,
  Value<String> mode,
  Value<bool> enabled,
  Value<bool> includeSourceFolder,
  Value<String> destinationPrefix,
  Value<String> filtersJson,
  Value<String> scheduleType,
  Value<int> intervalMinutes,
  Value<int> debounceSeconds,
  Value<String> conflictPolicy,
  Value<String> conflictSuffix,
  Value<int> maxDeleteCount,
  Value<double> maxDeletePercent,
  Value<bool> trashEnabled,
  Value<String> trashPath,
  Value<int> trashRetentionDays,
  Value<String> encryptionMode,
  Value<String?> cryptKeyId,
  Value<String> networkConstraint,
  Value<bool> batteryAware,
  Value<bool> chargingOnly,
  Value<String> status,
  Value<bool> needsResync,
  Value<String?> lastRunId,
  required int createdAt,
  required int updatedAt,
  Value<String> excludeJson,
  Value<int> rowid,
});
typedef $$SyncPairsTableUpdateCompanionBuilder = SyncPairsCompanion Function({
  Value<String> id,
  Value<String> repositoryId,
  Value<String> name,
  Value<String> sourcesJson,
  Value<String> destinationsJson,
  Value<String> mode,
  Value<bool> enabled,
  Value<bool> includeSourceFolder,
  Value<String> destinationPrefix,
  Value<String> filtersJson,
  Value<String> scheduleType,
  Value<int> intervalMinutes,
  Value<int> debounceSeconds,
  Value<String> conflictPolicy,
  Value<String> conflictSuffix,
  Value<int> maxDeleteCount,
  Value<double> maxDeletePercent,
  Value<bool> trashEnabled,
  Value<String> trashPath,
  Value<int> trashRetentionDays,
  Value<String> encryptionMode,
  Value<String?> cryptKeyId,
  Value<String> networkConstraint,
  Value<bool> batteryAware,
  Value<bool> chargingOnly,
  Value<String> status,
  Value<bool> needsResync,
  Value<String?> lastRunId,
  Value<int> createdAt,
  Value<int> updatedAt,
  Value<String> excludeJson,
  Value<int> rowid,
});

class $$SyncPairsTableFilterComposer
    extends Composer<_$NewerDatabaseException, $SyncPairsTable> {
  $$SyncPairsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourcesJson => $composableBuilder(
    column: $table.sourcesJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get destinationsJson => $composableBuilder(
    column: $table.destinationsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get enabled => $composableBuilder(
    column: $table.enabled,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get includeSourceFolder => $composableBuilder(
    column: $table.includeSourceFolder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get destinationPrefix => $composableBuilder(
    column: $table.destinationPrefix,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get filtersJson => $composableBuilder(
    column: $table.filtersJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get scheduleType => $composableBuilder(
    column: $table.scheduleType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get intervalMinutes => $composableBuilder(
    column: $table.intervalMinutes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get debounceSeconds => $composableBuilder(
    column: $table.debounceSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conflictPolicy => $composableBuilder(
    column: $table.conflictPolicy,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get conflictSuffix => $composableBuilder(
    column: $table.conflictSuffix,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get maxDeleteCount => $composableBuilder(
    column: $table.maxDeleteCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get maxDeletePercent => $composableBuilder(
    column: $table.maxDeletePercent,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get trashEnabled => $composableBuilder(
    column: $table.trashEnabled,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trashPath => $composableBuilder(
    column: $table.trashPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get trashRetentionDays => $composableBuilder(
    column: $table.trashRetentionDays,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get encryptionMode => $composableBuilder(
    column: $table.encryptionMode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get cryptKeyId => $composableBuilder(
    column: $table.cryptKeyId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get networkConstraint => $composableBuilder(
    column: $table.networkConstraint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get batteryAware => $composableBuilder(
    column: $table.batteryAware,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get chargingOnly => $composableBuilder(
    column: $table.chargingOnly,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get needsResync => $composableBuilder(
    column: $table.needsResync,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lastRunId => $composableBuilder(
    column: $table.lastRunId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get excludeJson => $composableBuilder(
    column: $table.excludeJson,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncPairsTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $SyncPairsTable> {
  $$SyncPairsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourcesJson => $composableBuilder(
    column: $table.sourcesJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get destinationsJson => $composableBuilder(
    column: $table.destinationsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get enabled => $composableBuilder(
    column: $table.enabled,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get includeSourceFolder => $composableBuilder(
    column: $table.includeSourceFolder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get destinationPrefix => $composableBuilder(
    column: $table.destinationPrefix,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get filtersJson => $composableBuilder(
    column: $table.filtersJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get scheduleType => $composableBuilder(
    column: $table.scheduleType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get intervalMinutes => $composableBuilder(
    column: $table.intervalMinutes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get debounceSeconds => $composableBuilder(
    column: $table.debounceSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conflictPolicy => $composableBuilder(
    column: $table.conflictPolicy,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get conflictSuffix => $composableBuilder(
    column: $table.conflictSuffix,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get maxDeleteCount => $composableBuilder(
    column: $table.maxDeleteCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get maxDeletePercent => $composableBuilder(
    column: $table.maxDeletePercent,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get trashEnabled => $composableBuilder(
    column: $table.trashEnabled,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trashPath => $composableBuilder(
    column: $table.trashPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get trashRetentionDays => $composableBuilder(
    column: $table.trashRetentionDays,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get encryptionMode => $composableBuilder(
    column: $table.encryptionMode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get cryptKeyId => $composableBuilder(
    column: $table.cryptKeyId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get networkConstraint => $composableBuilder(
    column: $table.networkConstraint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get batteryAware => $composableBuilder(
    column: $table.batteryAware,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get chargingOnly => $composableBuilder(
    column: $table.chargingOnly,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get needsResync => $composableBuilder(
    column: $table.needsResync,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lastRunId => $composableBuilder(
    column: $table.lastRunId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get excludeJson => $composableBuilder(
    column: $table.excludeJson,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncPairsTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $SyncPairsTable> {
  $$SyncPairsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get repositoryId => $composableBuilder(
    column: $table.repositoryId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get sourcesJson => $composableBuilder(
    column: $table.sourcesJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get destinationsJson => $composableBuilder(
    column: $table.destinationsJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get mode =>
      $composableBuilder(column: $table.mode, builder: (column) => column);

  GeneratedColumn<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => column);

  GeneratedColumn<bool> get includeSourceFolder => $composableBuilder(
    column: $table.includeSourceFolder,
    builder: (column) => column,
  );

  GeneratedColumn<String> get destinationPrefix => $composableBuilder(
    column: $table.destinationPrefix,
    builder: (column) => column,
  );

  GeneratedColumn<String> get filtersJson => $composableBuilder(
    column: $table.filtersJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get scheduleType => $composableBuilder(
    column: $table.scheduleType,
    builder: (column) => column,
  );

  GeneratedColumn<int> get intervalMinutes => $composableBuilder(
    column: $table.intervalMinutes,
    builder: (column) => column,
  );

  GeneratedColumn<int> get debounceSeconds => $composableBuilder(
    column: $table.debounceSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<String> get conflictPolicy => $composableBuilder(
    column: $table.conflictPolicy,
    builder: (column) => column,
  );

  GeneratedColumn<String> get conflictSuffix => $composableBuilder(
    column: $table.conflictSuffix,
    builder: (column) => column,
  );

  GeneratedColumn<int> get maxDeleteCount => $composableBuilder(
    column: $table.maxDeleteCount,
    builder: (column) => column,
  );

  GeneratedColumn<double> get maxDeletePercent => $composableBuilder(
    column: $table.maxDeletePercent,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get trashEnabled => $composableBuilder(
    column: $table.trashEnabled,
    builder: (column) => column,
  );

  GeneratedColumn<String> get trashPath =>
      $composableBuilder(column: $table.trashPath, builder: (column) => column);

  GeneratedColumn<int> get trashRetentionDays => $composableBuilder(
    column: $table.trashRetentionDays,
    builder: (column) => column,
  );

  GeneratedColumn<String> get encryptionMode => $composableBuilder(
    column: $table.encryptionMode,
    builder: (column) => column,
  );

  GeneratedColumn<String> get cryptKeyId => $composableBuilder(
    column: $table.cryptKeyId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get networkConstraint => $composableBuilder(
    column: $table.networkConstraint,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get batteryAware => $composableBuilder(
    column: $table.batteryAware,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get chargingOnly => $composableBuilder(
    column: $table.chargingOnly,
    builder: (column) => column,
  );

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<bool> get needsResync => $composableBuilder(
    column: $table.needsResync,
    builder: (column) => column,
  );

  GeneratedColumn<String> get lastRunId =>
      $composableBuilder(column: $table.lastRunId, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get excludeJson => $composableBuilder(
    column: $table.excludeJson,
    builder: (column) => column,
  );
}

class $$SyncPairsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $SyncPairsTable,
          SyncPairRecord,
          $$SyncPairsTableFilterComposer,
          $$SyncPairsTableOrderingComposer,
          $$SyncPairsTableAnnotationComposer,
          $$SyncPairsTableCreateCompanionBuilder,
          $$SyncPairsTableUpdateCompanionBuilder,
          (
            SyncPairRecord,
            BaseReferences<
              _$NewerDatabaseException,
              $SyncPairsTable,
              SyncPairRecord
            >,
          ),
          SyncPairRecord,
          PrefetchHooks Function()
        > {
  $$SyncPairsTableTableManager(
    _$NewerDatabaseException db,
    $SyncPairsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncPairsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncPairsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncPairsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> repositoryId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> sourcesJson = const Value.absent(),
                Value<String> destinationsJson = const Value.absent(),
                Value<String> mode = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<bool> includeSourceFolder = const Value.absent(),
                Value<String> destinationPrefix = const Value.absent(),
                Value<String> filtersJson = const Value.absent(),
                Value<String> scheduleType = const Value.absent(),
                Value<int> intervalMinutes = const Value.absent(),
                Value<int> debounceSeconds = const Value.absent(),
                Value<String> conflictPolicy = const Value.absent(),
                Value<String> conflictSuffix = const Value.absent(),
                Value<int> maxDeleteCount = const Value.absent(),
                Value<double> maxDeletePercent = const Value.absent(),
                Value<bool> trashEnabled = const Value.absent(),
                Value<String> trashPath = const Value.absent(),
                Value<int> trashRetentionDays = const Value.absent(),
                Value<String> encryptionMode = const Value.absent(),
                Value<String?> cryptKeyId = const Value.absent(),
                Value<String> networkConstraint = const Value.absent(),
                Value<bool> batteryAware = const Value.absent(),
                Value<bool> chargingOnly = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<bool> needsResync = const Value.absent(),
                Value<String?> lastRunId = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<String> excludeJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncPairsCompanion(
                id: id,
                repositoryId: repositoryId,
                name: name,
                sourcesJson: sourcesJson,
                destinationsJson: destinationsJson,
                mode: mode,
                enabled: enabled,
                includeSourceFolder: includeSourceFolder,
                destinationPrefix: destinationPrefix,
                filtersJson: filtersJson,
                scheduleType: scheduleType,
                intervalMinutes: intervalMinutes,
                debounceSeconds: debounceSeconds,
                conflictPolicy: conflictPolicy,
                conflictSuffix: conflictSuffix,
                maxDeleteCount: maxDeleteCount,
                maxDeletePercent: maxDeletePercent,
                trashEnabled: trashEnabled,
                trashPath: trashPath,
                trashRetentionDays: trashRetentionDays,
                encryptionMode: encryptionMode,
                cryptKeyId: cryptKeyId,
                networkConstraint: networkConstraint,
                batteryAware: batteryAware,
                chargingOnly: chargingOnly,
                status: status,
                needsResync: needsResync,
                lastRunId: lastRunId,
                createdAt: createdAt,
                updatedAt: updatedAt,
                excludeJson: excludeJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String repositoryId,
                required String name,
                Value<String> sourcesJson = const Value.absent(),
                Value<String> destinationsJson = const Value.absent(),
                Value<String> mode = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<bool> includeSourceFolder = const Value.absent(),
                Value<String> destinationPrefix = const Value.absent(),
                Value<String> filtersJson = const Value.absent(),
                Value<String> scheduleType = const Value.absent(),
                Value<int> intervalMinutes = const Value.absent(),
                Value<int> debounceSeconds = const Value.absent(),
                Value<String> conflictPolicy = const Value.absent(),
                Value<String> conflictSuffix = const Value.absent(),
                Value<int> maxDeleteCount = const Value.absent(),
                Value<double> maxDeletePercent = const Value.absent(),
                Value<bool> trashEnabled = const Value.absent(),
                Value<String> trashPath = const Value.absent(),
                Value<int> trashRetentionDays = const Value.absent(),
                Value<String> encryptionMode = const Value.absent(),
                Value<String?> cryptKeyId = const Value.absent(),
                Value<String> networkConstraint = const Value.absent(),
                Value<bool> batteryAware = const Value.absent(),
                Value<bool> chargingOnly = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<bool> needsResync = const Value.absent(),
                Value<String?> lastRunId = const Value.absent(),
                required int createdAt,
                required int updatedAt,
                Value<String> excludeJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncPairsCompanion.insert(
                id: id,
                repositoryId: repositoryId,
                name: name,
                sourcesJson: sourcesJson,
                destinationsJson: destinationsJson,
                mode: mode,
                enabled: enabled,
                includeSourceFolder: includeSourceFolder,
                destinationPrefix: destinationPrefix,
                filtersJson: filtersJson,
                scheduleType: scheduleType,
                intervalMinutes: intervalMinutes,
                debounceSeconds: debounceSeconds,
                conflictPolicy: conflictPolicy,
                conflictSuffix: conflictSuffix,
                maxDeleteCount: maxDeleteCount,
                maxDeletePercent: maxDeletePercent,
                trashEnabled: trashEnabled,
                trashPath: trashPath,
                trashRetentionDays: trashRetentionDays,
                encryptionMode: encryptionMode,
                cryptKeyId: cryptKeyId,
                networkConstraint: networkConstraint,
                batteryAware: batteryAware,
                chargingOnly: chargingOnly,
                status: status,
                needsResync: needsResync,
                lastRunId: lastRunId,
                createdAt: createdAt,
                updatedAt: updatedAt,
                excludeJson: excludeJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncPairsTable, SyncPairRecord>(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $SyncPairsTable,
                    SyncPairRecord
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncPairsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $SyncPairsTable,
      SyncPairRecord,
      $$SyncPairsTableFilterComposer,
      $$SyncPairsTableOrderingComposer,
      $$SyncPairsTableAnnotationComposer,
      $$SyncPairsTableCreateCompanionBuilder,
      $$SyncPairsTableUpdateCompanionBuilder,
      (
        SyncPairRecord,
        BaseReferences<
          _$NewerDatabaseException,
          $SyncPairsTable,
          SyncPairRecord
        >,
      ),
      SyncPairRecord,
      PrefetchHooks Function()
    >;
typedef $$SyncPairTombstonesTableCreateCompanionBuilder =
    SyncPairTombstonesCompanion Function({
      required String id,
      required int deletedAt,
      Value<int> rowid,
    });
typedef $$SyncPairTombstonesTableUpdateCompanionBuilder =
    SyncPairTombstonesCompanion Function({
      Value<String> id,
      Value<int> deletedAt,
      Value<int> rowid,
    });

class $$SyncPairTombstonesTableFilterComposer
    extends Composer<_$NewerDatabaseException, $SyncPairTombstonesTable> {
  $$SyncPairTombstonesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncPairTombstonesTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $SyncPairTombstonesTable> {
  $$SyncPairTombstonesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get deletedAt => $composableBuilder(
    column: $table.deletedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncPairTombstonesTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $SyncPairTombstonesTable> {
  $$SyncPairTombstonesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get deletedAt =>
      $composableBuilder(column: $table.deletedAt, builder: (column) => column);
}

class $$SyncPairTombstonesTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $SyncPairTombstonesTable,
          SyncPairTombstoneRecord,
          $$SyncPairTombstonesTableFilterComposer,
          $$SyncPairTombstonesTableOrderingComposer,
          $$SyncPairTombstonesTableAnnotationComposer,
          $$SyncPairTombstonesTableCreateCompanionBuilder,
          $$SyncPairTombstonesTableUpdateCompanionBuilder,
          (
            SyncPairTombstoneRecord,
            BaseReferences<
              _$NewerDatabaseException,
              $SyncPairTombstonesTable,
              SyncPairTombstoneRecord
            >,
          ),
          SyncPairTombstoneRecord,
          PrefetchHooks Function()
        > {
  $$SyncPairTombstonesTableTableManager(
    _$NewerDatabaseException db,
    $SyncPairTombstonesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncPairTombstonesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncPairTombstonesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncPairTombstonesTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<int> deletedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncPairTombstonesCompanion(
                id: id,
                deletedAt: deletedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required int deletedAt,
                Value<int> rowid = const Value.absent(),
              }) => SyncPairTombstonesCompanion.insert(
                id: id,
                deletedAt: deletedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $SyncPairTombstonesTable,
                    SyncPairTombstoneRecord
                  >(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $SyncPairTombstonesTable,
                    SyncPairTombstoneRecord
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncPairTombstonesTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $SyncPairTombstonesTable,
      SyncPairTombstoneRecord,
      $$SyncPairTombstonesTableFilterComposer,
      $$SyncPairTombstonesTableOrderingComposer,
      $$SyncPairTombstonesTableAnnotationComposer,
      $$SyncPairTombstonesTableCreateCompanionBuilder,
      $$SyncPairTombstonesTableUpdateCompanionBuilder,
      (
        SyncPairTombstoneRecord,
        BaseReferences<
          _$NewerDatabaseException,
          $SyncPairTombstonesTable,
          SyncPairTombstoneRecord
        >,
      ),
      SyncPairTombstoneRecord,
      PrefetchHooks Function()
    >;
typedef $$SyncRunsTableCreateCompanionBuilder = SyncRunsCompanion Function({
  required String id,
  required String pairId,
  Value<String> triggerType,
  Value<String> mode,
  Value<bool> dryRun,
  Value<String> status,
  required int startedAt,
  Value<int?> finishedAt,
  Value<int?> heartbeatAt,
  Value<int> attempt,
  Value<String> statsJson,
  Value<String?> errorMessage,
  Value<String?> logPath,
  Value<int> rowid,
});
typedef $$SyncRunsTableUpdateCompanionBuilder = SyncRunsCompanion Function({
  Value<String> id,
  Value<String> pairId,
  Value<String> triggerType,
  Value<String> mode,
  Value<bool> dryRun,
  Value<String> status,
  Value<int> startedAt,
  Value<int?> finishedAt,
  Value<int?> heartbeatAt,
  Value<int> attempt,
  Value<String> statsJson,
  Value<String?> errorMessage,
  Value<String?> logPath,
  Value<int> rowid,
});

class $$SyncRunsTableFilterComposer
    extends Composer<_$NewerDatabaseException, $SyncRunsTable> {
  $$SyncRunsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pairId => $composableBuilder(
    column: $table.pairId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get triggerType => $composableBuilder(
    column: $table.triggerType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get dryRun => $composableBuilder(
    column: $table.dryRun,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get heartbeatAt => $composableBuilder(
    column: $table.heartbeatAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempt => $composableBuilder(
    column: $table.attempt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get statsJson => $composableBuilder(
    column: $table.statsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get logPath => $composableBuilder(
    column: $table.logPath,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncRunsTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $SyncRunsTable> {
  $$SyncRunsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pairId => $composableBuilder(
    column: $table.pairId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get triggerType => $composableBuilder(
    column: $table.triggerType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get dryRun => $composableBuilder(
    column: $table.dryRun,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get heartbeatAt => $composableBuilder(
    column: $table.heartbeatAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempt => $composableBuilder(
    column: $table.attempt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get statsJson => $composableBuilder(
    column: $table.statsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get logPath => $composableBuilder(
    column: $table.logPath,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncRunsTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $SyncRunsTable> {
  $$SyncRunsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get pairId =>
      $composableBuilder(column: $table.pairId, builder: (column) => column);

  GeneratedColumn<String> get triggerType => $composableBuilder(
    column: $table.triggerType,
    builder: (column) => column,
  );

  GeneratedColumn<String> get mode =>
      $composableBuilder(column: $table.mode, builder: (column) => column);

  GeneratedColumn<bool> get dryRun =>
      $composableBuilder(column: $table.dryRun, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get heartbeatAt => $composableBuilder(
    column: $table.heartbeatAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get attempt =>
      $composableBuilder(column: $table.attempt, builder: (column) => column);

  GeneratedColumn<String> get statsJson =>
      $composableBuilder(column: $table.statsJson, builder: (column) => column);

  GeneratedColumn<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => column,
  );

  GeneratedColumn<String> get logPath =>
      $composableBuilder(column: $table.logPath, builder: (column) => column);
}

class $$SyncRunsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $SyncRunsTable,
          SyncRunRecord,
          $$SyncRunsTableFilterComposer,
          $$SyncRunsTableOrderingComposer,
          $$SyncRunsTableAnnotationComposer,
          $$SyncRunsTableCreateCompanionBuilder,
          $$SyncRunsTableUpdateCompanionBuilder,
          (
            SyncRunRecord,
            BaseReferences<
              _$NewerDatabaseException,
              $SyncRunsTable,
              SyncRunRecord
            >,
          ),
          SyncRunRecord,
          PrefetchHooks Function()
        > {
  $$SyncRunsTableTableManager(_$NewerDatabaseException db, $SyncRunsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncRunsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncRunsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncRunsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> pairId = const Value.absent(),
                Value<String> triggerType = const Value.absent(),
                Value<String> mode = const Value.absent(),
                Value<bool> dryRun = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> startedAt = const Value.absent(),
                Value<int?> finishedAt = const Value.absent(),
                Value<int?> heartbeatAt = const Value.absent(),
                Value<int> attempt = const Value.absent(),
                Value<String> statsJson = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<String?> logPath = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncRunsCompanion(
                id: id,
                pairId: pairId,
                triggerType: triggerType,
                mode: mode,
                dryRun: dryRun,
                status: status,
                startedAt: startedAt,
                finishedAt: finishedAt,
                heartbeatAt: heartbeatAt,
                attempt: attempt,
                statsJson: statsJson,
                errorMessage: errorMessage,
                logPath: logPath,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String pairId,
                Value<String> triggerType = const Value.absent(),
                Value<String> mode = const Value.absent(),
                Value<bool> dryRun = const Value.absent(),
                Value<String> status = const Value.absent(),
                required int startedAt,
                Value<int?> finishedAt = const Value.absent(),
                Value<int?> heartbeatAt = const Value.absent(),
                Value<int> attempt = const Value.absent(),
                Value<String> statsJson = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<String?> logPath = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncRunsCompanion.insert(
                id: id,
                pairId: pairId,
                triggerType: triggerType,
                mode: mode,
                dryRun: dryRun,
                status: status,
                startedAt: startedAt,
                finishedAt: finishedAt,
                heartbeatAt: heartbeatAt,
                attempt: attempt,
                statsJson: statsJson,
                errorMessage: errorMessage,
                logPath: logPath,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncRunsTable, SyncRunRecord>(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $SyncRunsTable,
                    SyncRunRecord
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncRunsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $SyncRunsTable,
      SyncRunRecord,
      $$SyncRunsTableFilterComposer,
      $$SyncRunsTableOrderingComposer,
      $$SyncRunsTableAnnotationComposer,
      $$SyncRunsTableCreateCompanionBuilder,
      $$SyncRunsTableUpdateCompanionBuilder,
      (
        SyncRunRecord,
        BaseReferences<_$NewerDatabaseException, $SyncRunsTable, SyncRunRecord>,
      ),
      SyncRunRecord,
      PrefetchHooks Function()
    >;
typedef $$SyncConflictsTableCreateCompanionBuilder =
    SyncConflictsCompanion Function({
      required String id,
      required String pairId,
      required String runId,
      required String path,
      Value<String> localMetaJson,
      Value<String> remoteMetaJson,
      Value<String> resolution,
      Value<int?> resolvedAt,
      Value<int> rowid,
    });
typedef $$SyncConflictsTableUpdateCompanionBuilder =
    SyncConflictsCompanion Function({
      Value<String> id,
      Value<String> pairId,
      Value<String> runId,
      Value<String> path,
      Value<String> localMetaJson,
      Value<String> remoteMetaJson,
      Value<String> resolution,
      Value<int?> resolvedAt,
      Value<int> rowid,
    });

class $$SyncConflictsTableFilterComposer
    extends Composer<_$NewerDatabaseException, $SyncConflictsTable> {
  $$SyncConflictsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pairId => $composableBuilder(
    column: $table.pairId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localMetaJson => $composableBuilder(
    column: $table.localMetaJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get remoteMetaJson => $composableBuilder(
    column: $table.remoteMetaJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get resolution => $composableBuilder(
    column: $table.resolution,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get resolvedAt => $composableBuilder(
    column: $table.resolvedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncConflictsTableOrderingComposer
    extends Composer<_$NewerDatabaseException, $SyncConflictsTable> {
  $$SyncConflictsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pairId => $composableBuilder(
    column: $table.pairId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localMetaJson => $composableBuilder(
    column: $table.localMetaJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get remoteMetaJson => $composableBuilder(
    column: $table.remoteMetaJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get resolution => $composableBuilder(
    column: $table.resolution,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get resolvedAt => $composableBuilder(
    column: $table.resolvedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncConflictsTableAnnotationComposer
    extends Composer<_$NewerDatabaseException, $SyncConflictsTable> {
  $$SyncConflictsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get pairId =>
      $composableBuilder(column: $table.pairId, builder: (column) => column);

  GeneratedColumn<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => column);

  GeneratedColumn<String> get path =>
      $composableBuilder(column: $table.path, builder: (column) => column);

  GeneratedColumn<String> get localMetaJson => $composableBuilder(
    column: $table.localMetaJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get remoteMetaJson => $composableBuilder(
    column: $table.remoteMetaJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get resolution => $composableBuilder(
    column: $table.resolution,
    builder: (column) => column,
  );

  GeneratedColumn<int> get resolvedAt => $composableBuilder(
    column: $table.resolvedAt,
    builder: (column) => column,
  );
}

class $$SyncConflictsTableTableManager
    extends
        RootTableManager<
          _$NewerDatabaseException,
          $SyncConflictsTable,
          SyncConflictRecord,
          $$SyncConflictsTableFilterComposer,
          $$SyncConflictsTableOrderingComposer,
          $$SyncConflictsTableAnnotationComposer,
          $$SyncConflictsTableCreateCompanionBuilder,
          $$SyncConflictsTableUpdateCompanionBuilder,
          (
            SyncConflictRecord,
            BaseReferences<
              _$NewerDatabaseException,
              $SyncConflictsTable,
              SyncConflictRecord
            >,
          ),
          SyncConflictRecord,
          PrefetchHooks Function()
        > {
  $$SyncConflictsTableTableManager(
    _$NewerDatabaseException db,
    $SyncConflictsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncConflictsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncConflictsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncConflictsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> pairId = const Value.absent(),
                Value<String> runId = const Value.absent(),
                Value<String> path = const Value.absent(),
                Value<String> localMetaJson = const Value.absent(),
                Value<String> remoteMetaJson = const Value.absent(),
                Value<String> resolution = const Value.absent(),
                Value<int?> resolvedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncConflictsCompanion(
                id: id,
                pairId: pairId,
                runId: runId,
                path: path,
                localMetaJson: localMetaJson,
                remoteMetaJson: remoteMetaJson,
                resolution: resolution,
                resolvedAt: resolvedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String pairId,
                required String runId,
                required String path,
                Value<String> localMetaJson = const Value.absent(),
                Value<String> remoteMetaJson = const Value.absent(),
                Value<String> resolution = const Value.absent(),
                Value<int?> resolvedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncConflictsCompanion.insert(
                id: id,
                pairId: pairId,
                runId: runId,
                path: path,
                localMetaJson: localMetaJson,
                remoteMetaJson: remoteMetaJson,
                resolution: resolution,
                resolvedAt: resolvedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncConflictsTable, SyncConflictRecord>(table),
                  BaseReferences<
                    _$NewerDatabaseException,
                    $SyncConflictsTable,
                    SyncConflictRecord
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncConflictsTableProcessedTableManager =
    ProcessedTableManager<
      _$NewerDatabaseException,
      $SyncConflictsTable,
      SyncConflictRecord,
      $$SyncConflictsTableFilterComposer,
      $$SyncConflictsTableOrderingComposer,
      $$SyncConflictsTableAnnotationComposer,
      $$SyncConflictsTableCreateCompanionBuilder,
      $$SyncConflictsTableUpdateCompanionBuilder,
      (
        SyncConflictRecord,
        BaseReferences<
          _$NewerDatabaseException,
          $SyncConflictsTable,
          SyncConflictRecord
        >,
      ),
      SyncConflictRecord,
      PrefetchHooks Function()
    >;

class $NewerDatabaseExceptionManager {
  final _$NewerDatabaseException _db;
  $NewerDatabaseExceptionManager(this._db);
  $$RepositoriesTableTableManager get repositories =>
      $$RepositoriesTableTableManager(_db, _db.repositories);
  $$AppPreferencesTableTableManager get appPreferences =>
      $$AppPreferencesTableTableManager(_db, _db.appPreferences);
  $$SyncSessionsTableTableManager get syncSessions =>
      $$SyncSessionsTableTableManager(_db, _db.syncSessions);
  $$RepositorySnapshotRecordsTableTableManager get repositorySnapshotRecords =>
      $$RepositorySnapshotRecordsTableTableManager(
        _db,
        _db.repositorySnapshotRecords,
      );
  $$SnapshotDirectoryRecordsTableTableManager get snapshotDirectoryRecords =>
      $$SnapshotDirectoryRecordsTableTableManager(
        _db,
        _db.snapshotDirectoryRecords,
      );
  $$SnapshotDirectoryTreesTableTableManager get snapshotDirectoryTrees =>
      $$SnapshotDirectoryTreesTableTableManager(
        _db,
        _db.snapshotDirectoryTrees,
      );
  $$RepositoryStatsRecordsTableTableManager get repositoryStatsRecords =>
      $$RepositoryStatsRecordsTableTableManager(
        _db,
        _db.repositoryStatsRecords,
      );
  $$SyncJobsTableTableManager get syncJobs =>
      $$SyncJobsTableTableManager(_db, _db.syncJobs);
  $$ConnectionsTableTableManager get connections =>
      $$ConnectionsTableTableManager(_db, _db.connections);
  $$SyncPairsTableTableManager get syncPairs =>
      $$SyncPairsTableTableManager(_db, _db.syncPairs);
  $$SyncPairTombstonesTableTableManager get syncPairTombstones =>
      $$SyncPairTombstonesTableTableManager(_db, _db.syncPairTombstones);
  $$SyncRunsTableTableManager get syncRuns =>
      $$SyncRunsTableTableManager(_db, _db.syncRuns);
  $$SyncConflictsTableTableManager get syncConflicts =>
      $$SyncConflictsTableTableManager(_db, _db.syncConflicts);
}
