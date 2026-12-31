/// A bot (M6 service account) as `GET /api/v1/service-accounts` lists it.
/// Ids, a name and times only: the server never returns a code or a token
/// here.
class ServiceAccount {
  const ServiceAccount({
    required this.id,
    required this.username,
    required this.ownerAccountId,
    required this.status,
    this.createdAt,
    this.devices = const <ServiceAccountDevice>[],
    this.ownerSuspended = false,
  });

  final String id;
  final String username;
  final String ownerAccountId;
  final String status;
  final DateTime? createdAt;
  final List<ServiceAccountDevice> devices;

  /// It cannot sign in while its owner is suspended, whatever [status] says.
  final bool ownerSuspended;

  /// The devices that can still sign in.
  Iterable<ServiceAccountDevice> get liveDevices =>
      devices.where((device) => !device.revoked);

  /// Revoked for good: no device is left and a bot never gets a second one.
  bool get revoked => liveDevices.isEmpty;

  bool get suspended => status == 'suspended';

  /// This bot once the server has revoked [deviceId].
  ServiceAccount withRevoked(String deviceId) => ServiceAccount(
        id: id,
        username: username,
        ownerAccountId: ownerAccountId,
        status: status,
        createdAt: createdAt,
        ownerSuspended: ownerSuspended,
        devices: <ServiceAccountDevice>[
          for (final device in devices)
            device.id == deviceId
                ? ServiceAccountDevice(id: deviceId, revoked: true)
                : device,
        ],
      );

  factory ServiceAccount.fromJson(Map<String, Object?> json) => ServiceAccount(
        id: json['id'] as String,
        username: json['username'] as String,
        ownerAccountId: json['owner_account_id'] as String,
        status: json['status'] as String,
        createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
        ownerSuspended: json['owner_suspended'] == true,
        // Required: a row without its devices must not read as revoked.
        devices: <ServiceAccountDevice>[
          for (final device in json['devices'] as List)
            ServiceAccountDevice.fromJson(
              Map<String, Object?>.from(device as Map),
            ),
        ],
      );
}

class ServiceAccountDevice {
  const ServiceAccountDevice({required this.id, this.revoked = false});

  final String id;
  final bool revoked;

  factory ServiceAccountDevice.fromJson(Map<String, Object?> json) =>
      ServiceAccountDevice(
        id: json['id'] as String,
        revoked: json['revoked_at'] != null,
      );
}

/// The answer of `GET /api/v1/service-accounts`.
class ServiceAccountList {
  const ServiceAccountList({
    this.bots = const <ServiceAccount>[],
    this.openCodes = const <OpenServiceCode>[],
    this.truncated = false,
  });

  final List<ServiceAccount> bots;

  /// Setup codes no program has used yet. Empty from a server that does not
  /// list them.
  final List<OpenServiceCode> openCodes;

  /// The server holds more bots or codes than it listed.
  final bool truncated;
}

/// A setup code nobody used yet: whose bot it is for and until when it
/// works, never the code, which the server shows once and does not keep.
class OpenServiceCode {
  const OpenServiceCode({
    required this.id,
    required this.username,
    required this.ownerAccountId,
    required this.expiresAt,
  });

  final String id;
  final String username;
  final String ownerAccountId;
  final DateTime expiresAt;

  factory OpenServiceCode.fromJson(Map<String, Object?> json) =>
      OpenServiceCode(
        id: json['id'] as String,
        username: json['username'] as String,
        ownerAccountId: json['owner_account_id'] as String,
        expiresAt: DateTime.parse(json['expires_at'] as String),
      );
}

/// The request for a setup code went out and no usable answer came back: the
/// server may have made a code, which it will not send again.
class ServiceCodeLostException implements Exception {
  const ServiceCodeLostException();
}

/// The one-use code a bot's program enrols with. The server returns it once
/// and keeps only a hash, so it must never be stored or logged here.
class ServiceEnrollmentCode {
  const ServiceEnrollmentCode({required this.code, required this.expiresAt});

  final String code;
  final DateTime expiresAt;

  factory ServiceEnrollmentCode.fromJson(Map<String, Object?> json) =>
      ServiceEnrollmentCode(
        code: json['enrollment_code'] as String,
        expiresAt: DateTime.parse(json['expires_at'] as String),
      );
}
