import 'change.dart';

/// Outbox contract for durable local writes (K-5, ADR-001 §3).
///
/// A real SQLite adapter MUST write the business row and its outbox row in the
/// SAME transaction. This interface makes that requirement explicit and
/// testable; the in-memory implementation is for kernel tests only.
abstract class OutboxStore {
  /// Atomically append a change (producer guarantees single-transaction semantics).
  Future<void> append(ChangeRecord change);

  /// All pending, unsynced changes ordered by sequence.
  Future<List<ChangeRecord>> pending();

  /// Mark a change synced after an accepted push (idempotent).
  Future<void> markSynced(String changeId);

  /// Number of pending changes (observability: ADR-001 compliance).
  Future<int> pendingCount();
}
