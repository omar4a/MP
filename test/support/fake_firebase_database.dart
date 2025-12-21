import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database_platform_interface/firebase_database_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class FakeDatabasePlatform extends DatabasePlatform {
  FakeDatabasePlatform({FakeDatabaseStore? store, FirebaseApp? appInstance})
      : _store = store ?? FakeDatabaseStore(),
        super(app: appInstance);

  final FakeDatabaseStore _store;

  @override
  DatabasePlatform delegateFor({
    required FirebaseApp app,
    String? databaseURL,
  }) {
    return FakeDatabasePlatform(store: _store, appInstance: app);
  }

  @override
  DatabaseReferencePlatform ref([String? path]) {
    return FakeDatabaseReferencePlatform(_store, this, _normalizePath(path));
  }

  @override
  Map<String, Object?> getChannelArguments([Map<String, Object?>? other]) {
    return other ?? <String, Object?>{};
  }

  FakeDatabaseStore get store => _store;
}

class FakeDatabaseStore {
  final Map<String, dynamic> _root = {};
  final Map<String, StreamController<DatabaseEventPlatform>> _controllers = {};
  int _pushCounter = 0;

  String nextKey() {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    _pushCounter += 1;
    return 'push_${timestamp}_$_pushCounter';
  }

  DataSnapshotPlatform snapshot(String path) {
    final normalized = _normalizePath(path);
    final value = _read(normalized);
    return FakeDataSnapshotPlatform(
      FakeDatabaseReferencePlatform(this, FakeDatabasePlatform(store: this), normalized),
      normalized.isEmpty ? null : normalized.split('/').last,
      value,
    );
  }

  Object? readValue(String path) {
    return _read(_normalizePath(path));
  }

  void clear() {
    _root.clear();
  }

  Stream<DatabaseEventPlatform> observe(String path, DatabaseEventType type) {
    final normalized = _normalizePath(path);
    final key = _streamKey(normalized, type);
    final controller = _controllers.putIfAbsent(
      key,
      () => StreamController<DatabaseEventPlatform>.broadcast(
        onListen: () {
          _controllers[key]?.add(_eventForPath(normalized, type));
        },
      ),
    );
    return controller.stream;
  }

  Future<void> setValue(String path, Object? value) async {
    final normalized = _normalizePath(path);
    _write(normalized, _resolveServerValues(value));
    _notify(normalized);
  }

  Future<void> updateValue(String path, Map<String, Object?> updates) async {
    final normalized = _normalizePath(path);
    for (final entry in updates.entries) {
      final childPath = entry.key;
      final fullPath = _joinPath(normalized, childPath);
      _write(fullPath, _resolveServerValues(entry.value));
      _notify(fullPath);
    }
  }

  Object? _read(String path) {
    if (path.isEmpty) {
      return _root.isEmpty ? null : _root;
    }
    final segments = path.split('/');
    dynamic node = _root;
    for (final segment in segments) {
      if (node is! Map<String, dynamic>) {
        return null;
      }
      node = node[segment];
    }
    return node;
  }

  void _write(String path, Object? value) {
    if (path.isEmpty) {
      if (value == null) {
        _root.clear();
      } else if (value is Map<String, dynamic>) {
        _root
          ..clear()
          ..addAll(value);
      } else {
        _root
          ..clear()
          ..['value'] = value;
      }
      return;
    }
    final segments = path.split('/');
    Map<String, dynamic> node = _root;
    for (var i = 0; i < segments.length - 1; i += 1) {
      final segment = segments[i];
      final next = node[segment];
      if (next is Map<String, dynamic>) {
        node = next;
      } else {
        final created = <String, dynamic>{};
        node[segment] = created;
        node = created;
      }
    }
    final key = segments.last;
    if (value == null) {
      node.remove(key);
    } else {
      node[key] = value;
    }
  }

  void _notify(String changedPath) {
    final normalized = _normalizePath(changedPath);
    for (final entry in _controllers.entries) {
      final keyParts = entry.key.split('|');
      if (keyParts.length != 2) {
        continue;
      }
      final path = keyParts[0];
      if (_isAffected(path, normalized)) {
        final type = eventTypeFromString(keyParts[1]);
        entry.value.add(_eventForPath(path, type));
      }
    }
  }

  bool _isAffected(String watchPath, String changedPath) {
    if (watchPath.isEmpty) {
      return true;
    }
    if (changedPath == watchPath) {
      return true;
    }
    if (changedPath.startsWith('$watchPath/')) {
      return true;
    }
    if (watchPath.startsWith('$changedPath/')) {
      return true;
    }
    return false;
  }

  DatabaseEventPlatform _eventForPath(String path, DatabaseEventType type) {
    return FakeDatabaseEventPlatform(
      FakeDataSnapshotPlatform(
        FakeDatabaseReferencePlatform(
          this,
          FakeDatabasePlatform(store: this),
          path,
        ),
        path.isEmpty ? null : path.split('/').last,
        _read(path),
      ),
      type,
    );
  }

  String _streamKey(String path, DatabaseEventType type) {
    return '${_normalizePath(path)}|${eventTypeToString(type)}';
  }

  Object? _resolveServerValues(Object? value) {
    if (value is Map) {
      if (value.length == 1 && value['.sv'] == 'timestamp') {
        return DateTime.now().millisecondsSinceEpoch;
      }
      final resolved = <String, dynamic>{};
      value.forEach((key, entry) {
        if (key is String) {
          resolved[key] = _resolveServerValues(entry);
        }
      });
      return resolved;
    }
    if (value is List) {
      return value.map(_resolveServerValues).toList();
    }
    return value;
  }
}

class FakeDatabaseReferencePlatform
    with MockPlatformInterfaceMixin
    implements DatabaseReferencePlatform {
  FakeDatabaseReferencePlatform(this._store, this._database, this._path);

  final FakeDatabaseStore _store;
  final DatabasePlatform _database;
  final String _path;

  @override
  DatabasePlatform get database => _database;

  @override
  DatabaseReferencePlatform child(String path) {
    return FakeDatabaseReferencePlatform(
      _store,
      _database,
      _joinPath(_path, path),
    );
  }

  @override
  DatabaseReferencePlatform? get parent {
    if (_path.isEmpty) {
      return null;
    }
    final segments = _path.split('/');
    if (segments.length <= 1) {
      return FakeDatabaseReferencePlatform(_store, _database, '');
    }
    return FakeDatabaseReferencePlatform(
      _store,
      _database,
      segments.sublist(0, segments.length - 1).join('/'),
    );
  }

  @override
  DatabaseReferencePlatform root() {
    return FakeDatabaseReferencePlatform(_store, _database, '');
  }

  @override
  String? get key => _path.isEmpty ? null : _path.split('/').last;

  @override
  String get path => _path;

  @override
  DatabaseReferencePlatform get ref => this;

  @override
  DatabaseReferencePlatform push() {
    return child(_store.nextKey());
  }

  @override
  Future<void> set(Object? value) async {
    await _store.setValue(_path, value);
  }

  @override
  Future<void> setWithPriority(Object? value, Object? priority) async {
    await set(value);
  }

  @override
  Future<void> update(Map<String, Object?> value) async {
    await _store.updateValue(_path, value);
  }

  @override
  Future<void> setPriority(Object? priority) async {}

  @override
  Future<void> remove() async {
    await set(null);
  }

  @override
  Stream<DatabaseEventPlatform> observe(
    QueryModifiers modifiers,
    DatabaseEventType eventType,
  ) {
    return _store.observe(_path, eventType);
  }

  @override
  Future<DataSnapshotPlatform> get(QueryModifiers modifiers) async {
    return _store.snapshot(_path);
  }

  @override
  Stream<DatabaseEventPlatform> onChildAdded(QueryModifiers modifiers) {
    return observe(modifiers, DatabaseEventType.childAdded);
  }

  @override
  Stream<DatabaseEventPlatform> onChildRemoved(QueryModifiers modifiers) {
    return observe(modifiers, DatabaseEventType.childRemoved);
  }

  @override
  Stream<DatabaseEventPlatform> onChildChanged(QueryModifiers modifiers) {
    return observe(modifiers, DatabaseEventType.childChanged);
  }

  @override
  Stream<DatabaseEventPlatform> onChildMoved(QueryModifiers modifiers) {
    return observe(modifiers, DatabaseEventType.childMoved);
  }

  @override
  Stream<DatabaseEventPlatform> onValue(QueryModifiers modifiers) {
    return observe(modifiers, DatabaseEventType.value);
  }

  @override
  Future<void> keepSynced(QueryModifiers modifiers, bool value) async {}

  @override
  Future<TransactionResultPlatform> runTransaction(
    TransactionHandler transactionHandler, {
    bool applyLocally = true,
  }) {
    throw UnimplementedError('runTransaction not implemented');
  }

  @override
  OnDisconnectPlatform onDisconnect() {
    throw UnimplementedError('onDisconnect not implemented');
  }
}

class FakeDataSnapshotPlatform extends DataSnapshotPlatform {
  FakeDataSnapshotPlatform(this._ref, String? key, Object? value)
      : super(_ref, {
          'key': key,
          'value': value,
          'priority': null,
        });

  final DatabaseReferencePlatform _ref;

  @override
  DatabaseReferencePlatform get ref => _ref;

  @override
  DataSnapshotPlatform child(String childPath) {
    final value = this.value;
    if (value is Map) {
      final segments = _normalizePath(childPath).split('/');
      dynamic node = value;
      for (final segment in segments) {
        if (node is! Map) {
          node = null;
          break;
        }
        node = node[segment];
      }
      return FakeDataSnapshotPlatform(
        _ref.child(childPath),
        segments.isEmpty ? null : segments.last,
        node,
      );
    }
    return FakeDataSnapshotPlatform(_ref.child(childPath), null, null);
  }

  @override
  Iterable<DataSnapshotPlatform> get children {
    final value = this.value;
    if (value is Map) {
      return value.entries.map((entry) {
        return FakeDataSnapshotPlatform(
          _ref.child(entry.key.toString()),
          entry.key.toString(),
          entry.value,
        );
      });
    }
    return const Iterable<DataSnapshotPlatform>.empty();
  }
}

class FakeDatabaseEventPlatform extends DatabaseEventPlatform {
  FakeDatabaseEventPlatform(this._snapshot, DatabaseEventType type)
      : super({
          'eventType': eventTypeToString(type),
          'previousChildKey': null,
        });

  final DataSnapshotPlatform _snapshot;

  @override
  DataSnapshotPlatform get snapshot => _snapshot;
}

String _normalizePath(String? path) {
  if (path == null || path.isEmpty) {
    return '';
  }
  var normalized = path;
  if (normalized.startsWith('/')) {
    normalized = normalized.substring(1);
  }
  if (normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return normalized;
}

String _joinPath(String base, String child) {
  final normalizedBase = _normalizePath(base);
  final normalizedChild = _normalizePath(child);
  if (normalizedBase.isEmpty) {
    return normalizedChild;
  }
  if (normalizedChild.isEmpty) {
    return normalizedBase;
  }
  return '$normalizedBase/$normalizedChild';
}
