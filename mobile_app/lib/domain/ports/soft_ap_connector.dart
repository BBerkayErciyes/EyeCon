/// Why a SoftAP connection attempt failed (S1 spike).
///
/// Android reports almost nothing beyond "unavailable": a rejected system dialog, an SSID that
/// is not in range, a wrong passphrase and a timeout all end in `onUnavailable`. So
/// [unavailable] deliberately covers "not found" AND "wrong passphrase"; [userDenied] and
/// [timeout] are inferred from how long the attempt took (see `AndroidSoftApConnector`) and
/// are best-effort (not verified on a device).
enum SoftApFailure {
  /// The user rejected the system dialog (inferred: the attempt ended almost at once).
  userDenied,

  /// The network could not be joined: SSID not found, wrong passphrase, or the dialog was
  /// dismissed. Android does not tell these apart.
  unavailable,

  /// The attempt ran into its timeout.
  timeout,

  /// The network was joined and then lost (see [SoftApStatus.lost]); only used when a
  /// pending `connect` is cut off by a loss.
  connectionLost,

  /// Android 9 and older: `WifiNetworkSpecifier` does not exist (API < 29).
  unsupportedApi,

  /// A required permission is missing (`SecurityException`).
  permissionDenied,

  /// Empty SSID or a passphrase that is not 8..63 characters.
  invalidArguments,

  unknown,
}

enum SoftApStatus {
  /// Nothing requested (or disconnected on purpose).
  idle,

  /// Waiting for the system (the user may see a dialog).
  connecting,

  /// Joined; the process is bound to the SoftAP network.
  connected,

  /// Was joined, then the network went away (glasses out of range / off).
  lost,

  /// The last `connect` failed; see [SoftApState.failure].
  failed,
}

class SoftApState {
  final SoftApStatus status;
  final SoftApFailure? failure;

  const SoftApState(this.status, [this.failure]);

  static const SoftApState idle = SoftApState(SoftApStatus.idle);

  @override
  bool operator ==(Object other) =>
      other is SoftApState &&
      other.status == status &&
      other.failure == failure;

  @override
  int get hashCode => Object.hash(status, failure);

  /// Never contains the SSID or the passphrase.
  @override
  String toString() =>
      'SoftApState($status${failure == null ? '' : ', $failure'})';
}

class SoftApResult {
  final SoftApFailure? failure;

  const SoftApResult.success() : failure = null;

  const SoftApResult.failed(SoftApFailure this.failure);

  bool get isSuccess => failure == null;
}

/// Joins the glasses' SoftAP and binds the app's traffic to it. A spike: nothing in the app
/// calls it yet (see docs/softap_spike.md). The SSID and passphrase must never be logged.
abstract class SoftApConnector {
  SoftApState get state;

  Stream<SoftApState> get states;

  /// Completes when the network is available (and the process is bound to it) or the attempt
  /// failed. Never throws for expected failures. A second `connect` replaces the first.
  Future<SoftApResult> connect({
    required String ssid,
    required String passphrase,
    Duration timeout = const Duration(seconds: 30),
  });

  /// Releases the network request and the process binding. Always safe to call.
  Future<void> disconnect();
}
