import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

class CubeContract {
  CubeContract._({
    required this.schemaVersion,
    required this.name,
    required this.allowDegrade,
    required this.backends,
    required this.cubes,
    required this.capabilities,
  });

  final String schemaVersion;
  final String name;
  final bool allowDegrade;
  final Map<String, BackendSpec> backends;
  final Map<String, CubeSpec> cubes;
  final Map<String, String> capabilities;

  static Future<CubeContract> load() async {
    final raw = await rootBundle.loadString('assets/schema/cube_schema.json');
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const CubeContractError('cube_schema.json 根节点不是对象');
    }
    return CubeContract._fromJson(decoded);
  }

  factory CubeContract._fromJson(Map<String, dynamic> json) {
    final bool allowDegrade = _strictBool(json['allowDegrade'], 'allowDegrade');

    final backends = <String, BackendSpec>{};
    final rawBackends = json['backends'];
    if (rawBackends is Map) {
      rawBackends.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          backends[k.toString()] = BackendSpec._fromJson(k.toString(), v);
        }
      });
    }

    final cubes = <String, CubeSpec>{};
    final rawCubes = json['cubes'];
    if (rawCubes is Map) {
      rawCubes.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          cubes[k.toString()] = CubeSpec._fromJson(k.toString(), v);
        }
      });
    }

    final caps = <String, String>{};
    final rawCaps = json['capabilities'];
    if (rawCaps is Map) {
      rawCaps.forEach((k, v) => caps[k.toString()] = v.toString());
    }

    return CubeContract._(
      schemaVersion: (json['schemaVersion'] ?? '0').toString(),
      name: (json['name'] ?? 'unnamed').toString(),
      allowDegrade: allowDegrade,
      backends: backends,
      cubes: cubes,
      capabilities: caps,
    );
  }

  List<String> requiredCapabilities(String cubeName) {
    final cube = cubes[cubeName];
    if (cube == null) return const <String>[];
    return cube.requires;
  }

  bool hasCube(String cubeName) => cubes.containsKey(cubeName);

  static bool _strictBool(dynamic v, String key) {
    if (v is bool) return v;
    if (v == null) return false;

    throw CubeContractError('契约字段 "$key" 必须是严格布尔值，收到: ${v.runtimeType}');
  }
}

class BackendSpec {
  BackendSpec._({
    required this.name,
    required this.kind,
    required this.isolate,
    this.note,
  });

  final String name;
  final String kind;
  final bool isolate;
  final String? note;

  factory BackendSpec._fromJson(String name, Map<String, dynamic> json) {
    return BackendSpec._(
      name: name,
      kind: (json['kind'] ?? 'unknown').toString(),
      isolate: json['isolate'] == true,
      note: json['note']?.toString(),
    );
  }
}

class CubeSpec {
  CubeSpec._({
    required this.name,
    required this.description,
    required this.backend,
    required this.requires,
    required this.allowDegrade,
  });

  final String name;
  final String description;
  final String backend;
  final List<String> requires;
  final bool allowDegrade;

  factory CubeSpec._fromJson(String name, Map<String, dynamic> json) {
    final requires = <String>[];
    final rawReq = json['requires'];
    if (rawReq is List) {
      for (final e in rawReq) {
        requires.add(e.toString());
      }
    }
    return CubeSpec._(
      name: name,
      description: (json['description'] ?? '').toString(),
      backend: (json['backend'] ?? 'dart').toString(),
      requires: requires,
      allowDegrade: CubeContract._strictBool(
        json['allowDegrade'],
        '$name.allowDegrade',
      ),
    );
  }
}

class CubeContractError implements Exception {
  const CubeContractError(this.message);
  final String message;
  @override
  String toString() => 'CubeContractError: $message';
}
