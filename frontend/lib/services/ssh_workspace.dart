import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SshWorkspaceConfig {
  const SshWorkspaceConfig({
    required this.host,
    required this.port,
    required this.user,
    required this.auth,
    required this.secret,
    this.passphrase = '',
    this.verifiedAt = '',
    this.remoteInfo = '',
  });

  final String host;
  final int port;
  final String user;

  final String auth;

  final String secret;

  final String passphrase;

  final String verifiedAt;

  final String remoteInfo;

  bool get isPasswordAuth => auth != '私钥';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'host': host,
    'port': port,
    'user': user,
    'auth': auth,
    'secret': secret,
    'passphrase': passphrase,
    'verified_at': verifiedAt,
    'remote_info': remoteInfo,
  };

  factory SshWorkspaceConfig.fromJson(Map<String, dynamic> json) =>
      SshWorkspaceConfig(
        host: (json['host'] ?? '').toString(),
        port: int.tryParse((json['port'] ?? 22).toString()) ?? 22,
        user: (json['user'] ?? '').toString(),
        auth: (json['auth'] ?? '密码').toString(),
        secret: (json['secret'] ?? '').toString(),
        passphrase: (json['passphrase'] ?? '').toString(),
        verifiedAt: (json['verified_at'] ?? '').toString(),
        remoteInfo: (json['remote_info'] ?? '').toString(),
      );

  SshWorkspaceConfig copyWith({String? verifiedAt, String? remoteInfo}) =>
      SshWorkspaceConfig(
        host: host,
        port: port,
        user: user,
        auth: auth,
        secret: secret,
        passphrase: passphrase,
        verifiedAt: verifiedAt ?? this.verifiedAt,
        remoteInfo: remoteInfo ?? this.remoteInfo,
      );
}

class SshConnectResult {
  const SshConnectResult({
    required this.ok,
    this.error = '',
    this.remoteVersion = '',
    this.uname = '',
  });

  final bool ok;
  final String error;

  final String remoteVersion;

  final String uname;
}

class SshDirEntry {
  const SshDirEntry({
    required this.name,
    required this.isDirectory,
    required this.size,
    this.mtime,
  });

  final String name;
  final bool isDirectory;
  final int size;
  final DateTime? mtime;
}

class SshListing {
  const SshListing({required this.path, required this.entries});

  final String path;
  final List<SshDirEntry> entries;
}

class SshWorkspace {
  SshWorkspace();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _storageKey = 'tangram.ssh.v1';

  static const Duration _connectTimeout = Duration(seconds: 10);
  static const Duration _handshakeTimeout = Duration(seconds: 15);
  static const Duration _authTimeout = Duration(seconds: 15);
  static const Duration _execTimeout = Duration(seconds: 15);
  static const Duration _sftpTimeout = Duration(seconds: 20);

  Future<SshWorkspaceConfig?> load() async {
    try {
      final String? raw = await _storage.read(key: _storageKey);
      if (raw == null || raw.isEmpty) return null;
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return SshWorkspaceConfig.fromJson(Map<String, dynamic>.from(decoded));
    } on Object {
      return null;
    }
  }

  Future<void> save(SshWorkspaceConfig cfg) async {
    await _storage.write(key: _storageKey, value: jsonEncode(cfg.toJson()));
  }

  Future<void> delete() async {
    try {
      await _storage.delete(key: _storageKey);
    } on Object {}
  }

  Future<SSHClient> _open(SshWorkspaceConfig cfg) async {
    List<SSHKeyPair>? identities;
    SSHPasswordRequestHandler? onPassword;
    if (cfg.isPasswordAuth) {
      onPassword = () => cfg.secret;
    } else {
      identities = SSHKeyPair.fromPem(
        cfg.secret,
        cfg.passphrase.isEmpty ? null : cfg.passphrase,
      );
    }
    final SSHSocket socket = await SSHSocket.connect(
      cfg.host,
      cfg.port,
      timeout: _connectTimeout,
    );
    return SSHClient(
      socket,
      username: cfg.user,
      identities: identities,
      onPasswordRequest: onPassword,
      handshakeTimeout: _handshakeTimeout,
      authTimeout: _authTimeout,
      keepAliveInterval: null,
    );
  }

  Future<SshConnectResult> testConnection(SshWorkspaceConfig cfg) async {
    SSHClient? client;
    try {
      client = await _open(cfg);
      await client.authenticated.timeout(_authTimeout + _handshakeTimeout);
      final Uint8List echo = await client.run('echo ok').timeout(_execTimeout);
      final String echoOut = utf8.decode(echo, allowMalformed: true).trim();
      if (echoOut != 'ok') {
        return SshConnectResult(
          ok: false,
          error: '已登录但 exec 验证异常：`echo ok` 返回「${_clip(echoOut, 40)}」',
          remoteVersion: client.remoteVersion ?? '',
        );
      }
      final Uint8List uname = await client
          .run('uname -a')
          .timeout(_execTimeout);
      return SshConnectResult(
        ok: true,
        remoteVersion: client.remoteVersion ?? '',
        uname: _clip(utf8.decode(uname, allowMalformed: true).trim(), 80),
      );
    } on Object catch (e) {
      return SshConnectResult(ok: false, error: describeError(e));
    } finally {
      client?.close();
    }
  }

  Future<String> runCommand(SshWorkspaceConfig cfg, String command) async {
    final SSHClient client = await _open(cfg);
    try {
      await client.authenticated.timeout(_authTimeout + _handshakeTimeout);
      final Uint8List out = await client.run(command).timeout(_execTimeout);
      return utf8.decode(out, allowMalformed: true);
    } finally {
      client.close();
    }
  }

  Future<SshListing> listDir(SshWorkspaceConfig cfg, String path) async {
    final SSHClient client = await _open(cfg);
    try {
      await client.authenticated.timeout(_authTimeout + _handshakeTimeout);
      final SftpClient sftp = await client.sftp();
      String dir = path;
      try {
        if (dir.isEmpty) {
          dir = await sftp.absolute('.').timeout(_sftpTimeout);
        }
        final List<SftpName> names = await sftp
            .listdir(dir)
            .timeout(_sftpTimeout);
        final List<SshDirEntry> entries = <SshDirEntry>[];
        for (final SftpName n in names) {
          if (n.filename == '.' || n.filename == '..') continue;
          entries.add(
            SshDirEntry(
              name: n.filename,
              isDirectory: n.attr.isDirectory,
              size: n.attr.size ?? 0,
              mtime: n.attr.modifyTime != null
                  ? DateTime.fromMillisecondsSinceEpoch(
                      n.attr.modifyTime! * 1000,
                    )
                  : null,
            ),
          );
        }
        entries.sort((SshDirEntry a, SshDirEntry b) {
          if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        return SshListing(path: dir, entries: entries);
      } finally {
        await sftp.close();
      }
    } finally {
      client.close();
    }
  }

  static String describeError(Object e) {
    if (e is SSHAuthFailError) {
      return '认证失败：用户名/密码或私钥未被服务器接受';
    }
    if (e is SSHKeyDecryptError) {
      return '私钥受口令保护：请填写密钥口令';
    }
    if (e is SSHKeyDecodeError) {
      return '私钥解析失败：请粘贴 OpenSSH 私钥全文（-----BEGIN ... PRIVATE KEY-----）';
    }
    if (e is SSHHandshakeError) {
      return 'SSH 握手失败/超时：${e.message}';
    }
    if (e is SSHAuthAbortError) {
      return '认证中断：${e.message}';
    }
    if (e is SSHChannelOpenError) {
      return '无法打开远端会话：${e.description}';
    }
    if (e is SftpStatusError) {
      return 'sftp 错误：${e.message}（code ${e.code}）';
    }
    if (e is SftpError) {
      return 'sftp 错误：${e.message}';
    }
    if (e is SocketException) {
      return '网络错误：${e.osError?.message ?? e.message}';
    }
    if (e is TimeoutException) {
      return '操作超时';
    }
    if (e is FormatException) {
      return '数据格式错误：${e.message}';
    }
    return '$e';
  }

  static String _clip(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max)}…';
}
