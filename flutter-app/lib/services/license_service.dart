import 'dart:convert';
import 'dart:math';
import '../models/media_info.dart';
import 'sha256_hasher.dart';

enum UserPlanStatus { trial, pro, free }

class LicenseVerificationResult {
  final bool valid;
  final String planCode; // '30D', '1YR', 'LIF'
  final String planLabel;
  final DateTime? expiresAt;
  final bool isLifetime;
  final String boundDeviceCode;
  final String? error;

  const LicenseVerificationResult({
    required this.valid,
    this.planCode = '',
    this.planLabel = '',
    this.expiresAt,
    this.isLifetime = false,
    this.boundDeviceCode = '',
    this.error,
  });
}

/// Offline RSA-1024 public-key license verifier & Free/Pro feature policy.
/// Only the PUBLIC key is embedded in the app — private signing keys remain
/// strictly offline on the developer's machine so keys cannot be forged even
/// when the app source code is public.
class LicenseService {
  static const int freeDailyShareLimit = 3;
  static const int freeMaxConcurrentDownloads = 2;
  static const Duration trialDuration = Duration(hours: 24);

  // RSA-1024 PUBLIC key (safe to publish — cannot be used to sign/forge keys)
  static const String _publicModulusHex =
      'c30353d9cc380c1d9a2ecdba7b0fdadef253a1868671a1819189a14c32602274'
      '16adb96cbbd7619fd6290f48a6cf7978753711ea751e4eda278ff31720dd8d59'
      '5164cd0f15e5a44f520217498e373af197ed60ad1dcc8e4e7e8c7437bd3a90ac'
      '3a12f38afb2e6677332e105a86dcb29c741a563903fbccc9400e47b8ce4893a9';
  static const String _publicExponentHex = '010001';

  static final BigInt _publicN = BigInt.parse(_publicModulusHex, radix: 16);
  static final BigInt _publicE = BigInt.parse(_publicExponentHex, radix: 16);

  /// Generates a short, human-friendly Device Code (e.g. `VG-8F3A-9C21`) that
  /// buyers send to the developer after manual payment so keys can be device-bound.
  static String generateDeviceCode() {
    final rng = Random.secure();
    String chunk() => List.generate(4, (_) => rng.nextInt(16).toRadixString(16).toUpperCase()).join();
    return 'VG-${chunk()}-${chunk()}';
  }

  /// 1080p, 2K, 4K, and 8K video downloads require VeloGrab Pro (720p & below are Free).
  static bool isVideoFormatPro(MediaFormat format) {
    if (format.type != 'Video') return false;
    return format.height >= 1080;
  }

  /// 320 kbps Studio MP3 requires VeloGrab Pro (192k, 128k & Original audio are Free).
  static bool isAudioFormatPro(MediaFormat format) {
    return format.isMp3 && format.mp3Bitrate >= 320;
  }

  static bool isFormatPro(MediaFormat format) {
    return isVideoFormatPro(format) || isAudioFormatPro(format);
  }

  static List<int> _decodeBase64Url(String input) {
    var normalized = input.replaceAll('-', '+').replaceAll('_', '/');
    while (normalized.length % 4 != 0) {
      normalized += '=';
    }
    return base64Decode(normalized);
  }

  static BigInt _bytesToBigInt(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    final hex = sb.toString();
    return hex.isEmpty ? BigInt.zero : BigInt.parse(hex, radix: 16);
  }

  static String _planLabel(String code) {
    switch (code) {
      case '30D':
        return 'Pro Monthly (30 Days)';
      case '1YR':
        return 'Pro Yearly (1 Year)';
      case 'LIF':
        return 'Pro Lifetime';
      default:
        return 'VeloGrab Pro';
    }
  }

  /// Cryptographically verifies a `VGRB-<payload>.<signature>` license key offline.
  static LicenseVerificationResult verifyKey(
    String rawKey, {
    required String localDeviceCode,
    DateTime? now,
  }) {
    final cleaned = rawKey.trim().replaceAll(RegExp(r'\s+'), '');
    if (!cleaned.startsWith('VGRB-')) {
      return const LicenseVerificationResult(
        valid: false,
        error: 'Invalid key format. Keys must start with "VGRB-".',
      );
    }

    final body = cleaned.substring(5);
    final parts = body.split('.');
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) {
      return const LicenseVerificationResult(
        valid: false,
        error: 'Incomplete or corrupted license key.',
      );
    }

    try {
      final payloadBytes = _decodeBase64Url(parts[0]);
      final sigBytes = _decodeBase64Url(parts[1]);
      if (sigBytes.isEmpty) {
        return const LicenseVerificationResult(valid: false, error: 'Missing license signature.');
      }

      // 1. RSA-1024 public-key verification against SHA-256(payload)
      final expectedHashHex = Sha256Hasher.hashBytes(payloadBytes);
      final expectedHashInt = BigInt.parse(expectedHashHex, radix: 16);
      final sigInt = _bytesToBigInt(sigBytes);
      final recovered = sigInt.modPow(_publicE, _publicN);
      if (recovered != expectedHashInt) {
        return const LicenseVerificationResult(
          valid: false,
          error: 'Invalid license key signature. Please double-check your key.',
        );
      }

      // 2. Parse signed payload: VELOGRAB|<PLAN>|<EXPIRY_YYYYMMDD>|<DEVICE_CODE>|<NONCE>
      final payload = utf8.decode(payloadBytes);
      final fields = payload.split('|');
      if (fields.length < 5 || fields[0] != 'VELOGRAB') {
        return const LicenseVerificationResult(valid: false, error: 'Unrecognized license payload.');
      }

      final planCode = fields[1].trim().toUpperCase();
      final expiryRaw = fields[2].trim();
      final boundDevice = fields[3].trim().toUpperCase();
      final localNorm = localDeviceCode.trim().toUpperCase();

      // 3. Check Device Code binding
      if (boundDevice != 'ANY' && boundDevice != localNorm) {
        return LicenseVerificationResult(
          valid: false,
          boundDeviceCode: boundDevice,
          error: 'This key is bound to Device Code $boundDevice (your device is $localNorm).',
        );
      }

      // 4. Check Expiry Date
      final isLifetime = planCode == 'LIF' || expiryRaw == '99991231';
      DateTime? expiresAt;
      if (!isLifetime) {
        if (expiryRaw.length != 8) {
          return const LicenseVerificationResult(valid: false, error: 'Invalid expiry date in key.');
        }
        final y = int.tryParse(expiryRaw.substring(0, 4));
        final m = int.tryParse(expiryRaw.substring(4, 6));
        final d = int.tryParse(expiryRaw.substring(6, 8));
        if (y == null || m == null || d == null) {
          return const LicenseVerificationResult(valid: false, error: 'Malformed expiry date.');
        }
        expiresAt = DateTime(y, m, d, 23, 59, 59);
        final current = now ?? DateTime.now();
        if (current.isAfter(expiresAt)) {
          return LicenseVerificationResult(
            valid: false,
            planCode: planCode,
            planLabel: _planLabel(planCode),
            expiresAt: expiresAt,
            boundDeviceCode: boundDevice,
            error: 'This license key expired on $y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}.',
          );
        }
      }

      return LicenseVerificationResult(
        valid: true,
        planCode: planCode,
        planLabel: _planLabel(planCode),
        expiresAt: expiresAt,
        isLifetime: isLifetime,
        boundDeviceCode: boundDevice,
      );
    } catch (_) {
      return const LicenseVerificationResult(
        valid: false,
        error: 'Could not read license key. Make sure you copied the entire key.',
      );
    }
  }
}
