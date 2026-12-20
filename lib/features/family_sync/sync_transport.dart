// Modular SyncTransport abstraction so Wi-Fi LAN (Option A) and future
// Bluetooth / Nearby Connections (Option B) share the exact same SyncEngine & SyncCrypto.

class SyncPeerInfo {
  const SyncPeerInfo({
    required this.deviceId,
    required this.name,
    required this.host,
    required this.port,
    required this.familyHash,
    this.isManual = false,
  });

  final String deviceId;
  final String name;
  final String host;
  final int port;
  final String familyHash;
  final bool isManual;
}

class BillPaymentCandidate {
  const BillPaymentCandidate({
    required this.txId,
    required this.billId,
    required this.billName,
    required this.monthKey,
    required this.memberId,
    required this.memberName,
    required this.deviceId,
    required this.walletScope,
    this.walletId,
    required this.walletLabel,
    required this.amount,
    required this.paidAt,
    required this.updatedAt,
    required this.isLocal,
    this.categoryId,
  });

  final String txId;
  final String billId;
  final String billName;
  final String monthKey;
  final String memberId;
  final String memberName;
  final String deviceId;
  final String walletScope; // 'shared' | 'personal'
  final String? walletId; // null when personal wallet from peer
  final String walletLabel;
  final int amount;
  final int paidAt;
  final int updatedAt;
  final bool isLocal;
  final String? categoryId;
}

class BillPaymentConflict {
  const BillPaymentConflict({
    required this.billId,
    required this.billName,
    required this.monthKey,
    required this.localCandidate,
    required this.peerCandidate,
  });

  final String billId;
  final String billName;
  final String monthKey;
  final BillPaymentCandidate localCandidate;
  final BillPaymentCandidate peerCandidate;

  String get conflictKey => '${billId}_$monthKey';
}

enum BillConflictChoice {
  keepLocal,
  keepPeer,
  keepBoth,
}

class BillConflictResolution {
  const BillConflictResolution({
    required this.conflict,
    required this.choice,
  });

  final BillPaymentConflict conflict;
  final BillConflictChoice choice;
}

class SyncRunResult {
  const SyncRunResult({
    required this.peerName,
    required this.sentRecords,
    required this.receivedApplied,
    required this.receivedSkipped,
    this.billConflicts = const [],
  });

  final String peerName;
  final int sentRecords;
  final int receivedApplied;
  final int receivedSkipped;
  final List<BillPaymentConflict> billConflicts;
}

abstract class SyncTransport {
  Stream<List<SyncPeerInfo>> get discoveredPeers;
  Future<int> startHostAndDiscovery();
  Future<void> stopAll();
  Future<SyncRunResult> syncWithPeer(
    SyncPeerInfo peer, {
    bool fullSync = false,
  });
}
