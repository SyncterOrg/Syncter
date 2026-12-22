/// A person who may approve a restore of a workspace backup.
class RestoreApprover {
  const RestoreApprover({required this.userId, required this.email});

  factory RestoreApprover.fromJson(Map<String, dynamic> json) {
    return RestoreApprover(
      userId: json['userId'] as String? ?? '',
      email: json['email'] as String? ?? '',
    );
  }

  final String userId;
  final String email;
}

/// What a restore, a whole-backup download or a copy out asks approval for.
/// Sent to the engine as the request's details; approvers read it.
class RestoreRequestDetails {
  const RestoreRequestDetails({
    required this.backupId,
    required this.backupName,
    required this.scope,
    this.versionAt,
    this.paths = const [],
    this.itemCount = 0,
    this.totalSize = 0,
  });

  factory RestoreRequestDetails.fromJson(Map<String, dynamic> json) {
    return RestoreRequestDetails(
      backupId: json['backupId'] as String? ?? '',
      backupName: json['backupName'] as String? ?? '',
      scope: json['scope'] as String? ?? '',
      versionAt: DateTime.tryParse(json['versionAt'] as String? ?? ''),
      paths: (json['paths'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(growable: false),
      itemCount: (json['itemCount'] as num?)?.toInt() ?? 0,
      totalSize: (json['totalSize'] as num?)?.toInt() ?? 0,
    );
  }

  /// `restore` (selected items), `whole_backup`, `bulk_download`, `copy_out` or
  /// `password_key`.
  final String scope;
  final String backupId;
  final String backupName;
  final DateTime? versionAt;
  final List<String> paths;
  final int itemCount;
  final int totalSize;

  Map<String, dynamic> toJson() => {
    'backupId': backupId,
    'backupName': backupName,
    'scope': scope,
    if (versionAt != null) 'versionAt': versionAt!.toUtc().toIso8601String(),
    'paths': paths,
    'itemCount': itemCount,
    'totalSize': totalSize,
  };
}

/// A restore request as the server returns it. [details] is null for a
/// reader who is neither the requester nor a named approver.
class WorkspaceRestoreRequest {
  const WorkspaceRestoreRequest({
    required this.id,
    required this.kind,
    required this.status,
    required this.requesterUserId,
    required this.requesterEmail,
    required this.requestedAt,
    required this.lifetime,
    required this.consumed,
    this.details,
    this.grantExpiresAt,
  });

  factory WorkspaceRestoreRequest.fromJson(Map<String, dynamic> json) {
    final details = json['details'];
    return WorkspaceRestoreRequest(
      id: json['id'] as String? ?? '',
      kind: json['kind'] as String? ?? '',
      status: json['status'] as String? ?? '',
      requesterUserId: json['requesterUserId'] as String? ?? '',
      requesterEmail: json['requesterEmail'] as String? ?? '',
      requestedAt:
          DateTime.tryParse(json['requestedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lifetime: json['lifetime'] as String? ?? '',
      consumed: json['consumed'] == true,
      details: details is Map<String, dynamic>
          ? RestoreRequestDetails.fromJson(details)
          : null,
      grantExpiresAt: DateTime.tryParse(
        json['grantExpiresAt'] as String? ?? '',
      ),
    );
  }

  final String id;
  final String kind;

  /// `pending`, `approved` or `denied`.
  final String status;
  final String requesterUserId;
  final String requesterEmail;
  final DateTime requestedAt;

  /// `one_use`, `24h`, `7d` or `unlimited`; set at approval.
  final String lifetime;
  final bool consumed;
  final RestoreRequestDetails? details;
  final DateTime? grantExpiresAt;

  bool get pending => status == 'pending';
  bool get denied => status == 'denied';

  /// Approved and still inside its lifetime (or unlimited).
  bool get grantOpen {
    if (status != 'approved') return false;
    if (lifetime == 'one_use') return !consumed;
    if (lifetime == 'unlimited' || grantExpiresAt == null) return true;
    return DateTime.now().isBefore(grantExpiresAt!);
  }
}

/// One audit entry. The app words [action]; the engine writes no English.
class AuditEntry {
  const AuditEntry({
    required this.id,
    required this.kind,
    required this.action,
    required this.at,
    required this.actorEmail,
    this.targetEmail = '',
    this.targetRole = '',
    this.backupId = '',
    this.backupName = '',
    this.versionAt,
    this.scope = '',
    this.files = const [],
    this.fileCount = 0,
  });

  factory AuditEntry.fromJson(Map<String, dynamic> json) {
    final actor = json['actor'] as Map<String, dynamic>? ?? const {};
    final target = json['target'] as Map<String, dynamic>? ?? const {};
    return AuditEntry(
      id: (json['id'] as num?)?.toInt() ?? 0,
      kind: json['kind'] as String? ?? '',
      action: json['action'] as String? ?? '',
      at:
          DateTime.tryParse(json['at'] as String? ?? '')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      actorEmail: actor['email'] as String? ?? '',
      targetEmail: target['email'] as String? ?? '',
      targetRole: target['role'] as String? ?? '',
      backupId: target['backupId'] as String? ?? '',
      backupName: target['backupName'] as String? ?? '',
      versionAt: DateTime.tryParse(json['versionAt'] as String? ?? ''),
      scope: json['scope'] as String? ?? '',
      files: (json['files'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(growable: false),
      fileCount: (json['fileCount'] as num?)?.toInt() ?? 0,
    );
  }

  final int id;

  /// `restore`, `delete`, `member` or `other`.
  final String kind;
  final String action;
  final DateTime at;
  final String actorEmail;
  final String targetEmail;
  final String targetRole;
  final String backupId;
  final String backupName;
  final DateTime? versionAt;
  final String scope;
  final List<String> files;
  final int fileCount;
}

/// One page of audit entries, newest first. [nextBefore] is 0 at the end.
class AuditPage {
  const AuditPage({required this.entries, required this.nextBefore});

  final List<AuditEntry> entries;
  final int nextBefore;

  AuditPage append(AuditPage next) => AuditPage(
    entries: [...entries, ...next.entries],
    nextBefore: next.nextBefore,
  );
}

/// Company sign-in (OpenID Connect) of one workspace. The client secret is
/// never part of it; [clientSecretSet] says whether one is stored.
class WorkspaceSso {
  const WorkspaceSso({
    required this.issuer,
    required this.clientId,
    required this.clientSecretSet,
    required this.requireSignIn,
    required this.redirectUri,
  });

  factory WorkspaceSso.fromJson(Map<String, dynamic> json) {
    return WorkspaceSso(
      issuer: json['issuer'] as String? ?? '',
      clientId: json['clientId'] as String? ?? '',
      clientSecretSet: json['clientSecretSet'] == true,
      requireSignIn: json['requireSignIn'] == true,
      redirectUri: json['redirectUri'] as String? ?? '',
    );
  }

  final String issuer;
  final String clientId;
  final bool clientSecretSet;
  final bool requireSignIn;

  /// The address the identity provider sends people back to.
  final String redirectUri;
}

/// A domain claimed by a workspace. [dnsName] and [dnsValue] are the TXT
/// record to add; they stay until the domain is verified.
class WorkspaceDomain {
  const WorkspaceDomain({
    required this.domain,
    required this.verified,
    this.dnsName = '',
    this.dnsValue = '',
  });

  factory WorkspaceDomain.fromJson(Map<String, dynamic> json) {
    return WorkspaceDomain(
      domain: json['domain'] as String? ?? '',
      verified: json['verified'] == true,
      dnsName: json['dnsName'] as String? ?? '',
      dnsValue: json['dnsValue'] as String? ?? '',
    );
  }

  final String domain;
  final bool verified;
  final String dnsName;
  final String dnsValue;
}
