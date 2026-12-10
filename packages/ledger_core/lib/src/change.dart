/// A durable offline change record (ADR-001).
///
/// COMPAT-3: unknown fields in [payload] are preserved, never dropped.
class ChangeRecord {
  final String changeId; // UUID
  final String deviceId;
  final int revision;
  final int schemaVersion;
  final String entityType; // transaction | category | account | preference
  final String entityId;
  final Map<String, dynamic> payload;
  final String occurredAt; // RFC 3339

  const ChangeRecord({
    required this.changeId,
    required this.deviceId,
    required this.revision,
    required this.schemaVersion,
    required this.entityType,
    required this.entityId,
    required this.payload,
    required this.occurredAt,
  });

  Map<String, dynamic> toJson() => {
        'change_id': changeId,
        'device_id': deviceId,
        'revision': revision,
        'schema_version': schemaVersion,
        'entity_type': entityType,
        'entity_id': entityId,
        'payload': payload,
        'occurred_at': occurredAt,
      };

  factory ChangeRecord.fromJson(Map<String, dynamic> json) {
    return ChangeRecord(
      changeId: json['change_id'] as String,
      deviceId: json['device_id'] as String,
      revision: json['revision'] as int,
      schemaVersion: json['schema_version'] as int,
      entityType: json['entity_type'] as String,
      entityId: json['entity_id'] as String,
      // COMPAT-4: preserve unknown fields verbatim.
      payload: Map<String, dynamic>.from(json['payload'] as Map),
      occurredAt: json['occurred_at'] as String,
    );
  }
}

/// Result of applying a batch of changes to an outbox.
class OutboxResult {
  final List<String> accepted;
  final List<String> duplicates;
  final List<String> conflicts;
  final String cursor;

  const OutboxResult({
    required this.accepted,
    required this.duplicates,
    required this.conflicts,
    required this.cursor,
  });
}

/// In-memory idempotent outbox used by the kernel tests and the local sync
/// demo server. A production client uses a SQLite adapter with the same API.
///
/// RES-4: replaying the same change_id is a no-op (duplicate), not a second write.
/// A different payload for an existing change_id is a conflict, never an overwrite.
class InMemoryOutbox {
  final Map<String, ChangeRecord> _byId = {};

  OutboxResult apply(List<ChangeRecord> changes, {int cursor = 0}) {
    final accepted = <String>[];
    final duplicates = <String>[];
    final conflicts = <String>[];
    for (final change in changes) {
      final existing = _byId[change.changeId];
      if (existing == null) {
        _byId[change.changeId] = change;
        accepted.add(change.changeId);
      } else if (_samePayload(existing, change)) {
        duplicates.add(change.changeId);
      } else {
        conflicts.add(change.changeId);
      }
    }
    final next = cursor + accepted.length;
    return OutboxResult(
      accepted: accepted,
      duplicates: duplicates,
      conflicts: conflicts,
      cursor: next.toString(),
    );
  }

  bool _samePayload(ChangeRecord a, ChangeRecord b) {
    if (a.deviceId != b.deviceId || a.revision != b.revision) return false;
    if (a.payload.length != b.payload.length) return false;
    for (final entry in a.payload.entries) {
      if (b.payload[entry.key] != entry.value) return false;
    }
    return true;
  }

  int get length => _byId.length;
}
