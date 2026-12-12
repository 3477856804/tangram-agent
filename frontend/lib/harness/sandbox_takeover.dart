
library;

enum SandboxTakeoverLeaseStatus { requested, granted, released, expired }

class SandboxTakeoverLease {
  const SandboxTakeoverLease({
    required this.id,
    required this.holder,
    required this.reason,
    required this.requestedAt,
    required this.duration,
    this.grantedAt,
    this.status = SandboxTakeoverLeaseStatus.requested,
    this.releasedReason = '',
  });

  final String id;

  final String holder;

  final String reason;
  final DateTime requestedAt;

  final Duration duration;
  final DateTime? grantedAt;
  final SandboxTakeoverLeaseStatus status;

  final String releasedReason;

  DateTime get expiresAt =>
      (grantedAt ?? requestedAt).add(duration);

  bool isExpiredAt(DateTime now) =>
      status == SandboxTakeoverLeaseStatus.granted &&
      !now.isBefore(expiresAt);

  int remainingSecondsAt(DateTime now) {
    if (status != SandboxTakeoverLeaseStatus.granted) return 0;
    final int s = expiresAt.difference(now).inSeconds;
    return s > 0 ? s : 0;
  }

  SandboxTakeoverLease copyWith({
    SandboxTakeoverLeaseStatus? status,
    DateTime? grantedAt,
    String? releasedReason,
  }) =>
      SandboxTakeoverLease(
        id: id,
        holder: holder,
        reason: reason,
        requestedAt: requestedAt,
        duration: duration,
        grantedAt: grantedAt ?? this.grantedAt,
        status: status ?? this.status,
        releasedReason: releasedReason ?? this.releasedReason,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'holder': holder,
        'reason': reason,
        'status': status.name,
        'requested_at': requestedAt.toIso8601String(),
        if (grantedAt != null)
          'granted_at': grantedAt!.toIso8601String(),
        'expires_at': expiresAt.toIso8601String(),
        if (releasedReason.isNotEmpty) 'released_reason': releasedReason,
      };
}

class SandboxTakeover {
  SandboxTakeover({this.onAudit, DateTime Function()? now})
      : _nowFn = now;

  static const Duration defaultLease = Duration(minutes: 10);
  static const Duration maxLease = Duration(minutes: 10);

  final void Function(String action, Map<String, dynamic> detail)? onAudit;

  final DateTime Function()? _nowFn;
  DateTime _now() => _nowFn?.call() ?? DateTime.now();

  SandboxTakeoverLease? _lease;
  int _seq = 0;

  SandboxTakeoverLease? get activeLease {
    _sweepExpired();
    final SandboxTakeoverLease? l = _lease;
    if (l != null && l.status == SandboxTakeoverLeaseStatus.granted) {
      return l;
    }
    return null;
  }

  bool get isActive => activeLease != null;

  Map<String, dynamic> request({
    required String holder,
    required String reason,
    Duration? duration,
  }) {
    _sweepExpired();
    final SandboxTakeoverLease? existing = _lease;
    if (existing != null &&
        (existing.status == SandboxTakeoverLeaseStatus.requested ||
            existing.status == SandboxTakeoverLeaseStatus.granted)) {
      return <String, dynamic>{
        'ok': false,
        'status': 'already-active',
        'error': '已有接管租约生效或待授权，不能重复申请',
        'lease': existing.toJson(),
      };
    }
    Duration d = duration ?? defaultLease;
    if (d > maxLease) d = maxLease;
    if (d <= Duration.zero) d = defaultLease;
    final String id =
        'takeover-${_now().microsecondsSinceEpoch}-${_seq++}';
    final SandboxTakeoverLease lease = SandboxTakeoverLease(
      id: id,
      holder: holder,
      reason: reason,
      requestedAt: _now(),
      duration: d,
    );
    _lease = lease;
    _audit('takeover.request', lease, <String, dynamic>{
      'requested_seconds': d.inSeconds,
    });
    return <String, dynamic>{
      'ok': true,
      'status': 'requested',
      'lease': lease.toJson(),
    };
  }

  Map<String, dynamic> grant(String leaseId, {String by = 'human'}) {
    _sweepExpired();
    final SandboxTakeoverLease? l = _lease;
    if (l == null || l.id != leaseId) {
      return <String, dynamic>{
        'ok': false,
        'status': 'not-found',
        'error': '接管租约不存在：$leaseId',
      };
    }
    if (l.status != SandboxTakeoverLeaseStatus.requested) {
      return <String, dynamic>{
        'ok': false,
        'status': 'wrong-state',
        'error': '租约当前状态为 ${l.status.name}，不能授权',
        'lease': l.toJson(),
      };
    }
    final SandboxTakeoverLease granted = l.copyWith(
      status: SandboxTakeoverLeaseStatus.granted,
      grantedAt: _now(),
    );
    _lease = granted;
    _audit('takeover.grant', granted, <String, dynamic>{'by': by});
    return <String, dynamic>{
      'ok': true,
      'status': 'granted',
      'lease': granted.toJson(),
    };
  }

  Map<String, dynamic> release(
    String leaseId, {
    String by = 'human',
    String reason = 'done',
  }) {
    _sweepExpired();
    final SandboxTakeoverLease? l = _lease;
    if (l == null || l.id != leaseId) {
      return <String, dynamic>{
        'ok': false,
        'status': 'not-found',
        'error': '接管租约不存在：$leaseId',
      };
    }
    if (l.status != SandboxTakeoverLeaseStatus.requested &&
        l.status != SandboxTakeoverLeaseStatus.granted) {
      return <String, dynamic>{
        'ok': false,
        'status': 'wrong-state',
        'error': '租约当前状态为 ${l.status.name}，不能释放',
        'lease': l.toJson(),
      };
    }
    final SandboxTakeoverLease released = l.copyWith(
      status: SandboxTakeoverLeaseStatus.released,
      releasedReason: reason,
    );
    _lease = released;
    _audit('takeover.release', released, <String, dynamic>{
      'by': by,
      'released_reason': reason,
    });
    return <String, dynamic>{
      'ok': true,
      'status': 'released',
      'lease': released.toJson(),
    };
  }

  Map<String, dynamic> status() {
    final SandboxTakeoverLease? l = activeLease;
    return <String, dynamic>{
      'active': l != null,
      if (l != null) ...<String, dynamic>{
        'lease': l.toJson(),
        'remaining_seconds': l.remainingSecondsAt(_now()),
      },
      'max_lease_seconds': maxLease.inSeconds,
    };
  }

  void _sweepExpired() {
    final SandboxTakeoverLease? l = _lease;
    if (l == null) return;
    if (l.status == SandboxTakeoverLeaseStatus.granted &&
        l.isExpiredAt(_now())) {
      final SandboxTakeoverLease expired = l.copyWith(
        status: SandboxTakeoverLeaseStatus.expired,
        releasedReason: 'expired',
      );
      _lease = expired;
      _audit('takeover.expired', expired, <String, dynamic>{});
    }
  }

  void _audit(
    String action,
    SandboxTakeoverLease lease,
    Map<String, dynamic> extra,
  ) {
    final void Function(String, Map<String, dynamic>)? cb = onAudit;
    if (cb == null) return;
    final Map<String, dynamic> detail = <String, dynamic>{
      'lease': lease.id,
      'holder': lease.holder,
      'reason': lease.reason,
      'remaining_seconds': lease.remainingSecondsAt(_now()),
      ...extra,
    };
    try {
      cb(action, detail);
    } on Object {

    }
  }
}
