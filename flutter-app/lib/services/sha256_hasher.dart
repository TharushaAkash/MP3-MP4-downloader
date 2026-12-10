import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Pure-Dart FIPS 180-4 streaming SHA-256 implementation (zero external dependencies).
/// Runs file hashing inside a background Isolate so multi-GB 4K videos never block the UI.
class Sha256Hasher {
  static const List<int> _k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  final Uint32List _h = Uint32List.fromList(const [
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ]);
  final Uint8List _buffer = Uint8List(64);
  final Uint32List _w = Uint32List(64);
  int _bufLen = 0;
  int _totalBytes = 0;

  static int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xFFFFFFFF;

  void add(List<int> chunk) {
    int offset = 0;
    final len = chunk.length;
    _totalBytes += len;

    if (_bufLen > 0) {
      final take = (64 - _bufLen) < len ? (64 - _bufLen) : len;
      for (int i = 0; i < take; i++) {
        _buffer[_bufLen + i] = chunk[i];
      }
      _bufLen += take;
      offset += take;
      if (_bufLen == 64) {
        _processBlock(_buffer, 0);
        _bufLen = 0;
      }
    }

    while (offset + 64 <= len) {
      _processBlock(chunk, offset);
      offset += 64;
    }

    while (offset < len) {
      _buffer[_bufLen++] = chunk[offset++];
    }
  }

  void _processBlock(List<int> block, int off) {
    for (int i = 0; i < 16; i++) {
      final j = off + (i << 2);
      _w[i] = ((block[j] & 0xFF) << 24) |
          ((block[j + 1] & 0xFF) << 16) |
          ((block[j + 2] & 0xFF) << 8) |
          (block[j + 3] & 0xFF);
    }
    for (int i = 16; i < 64; i++) {
      final w15 = _w[i - 15];
      final w2 = _w[i - 2];
      final s0 = _rotr(w15, 7) ^ _rotr(w15, 18) ^ (w15 >>> 3);
      final s1 = _rotr(w2, 17) ^ _rotr(w2, 19) ^ (w2 >>> 10);
      _w[i] = (_w[i - 16] + s0 + _w[i - 7] + s1) & 0xFFFFFFFF;
    }

    int a = _h[0];
    int b = _h[1];
    int c = _h[2];
    int d = _h[3];
    int e = _h[4];
    int f = _h[5];
    int g = _h[6];
    int h = _h[7];

    for (int i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
      final temp1 = (h + s1 + ch + _k[i] + _w[i]) & 0xFFFFFFFF;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xFFFFFFFF;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xFFFFFFFF;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xFFFFFFFF;
    }

    _h[0] = (_h[0] + a) & 0xFFFFFFFF;
    _h[1] = (_h[1] + b) & 0xFFFFFFFF;
    _h[2] = (_h[2] + c) & 0xFFFFFFFF;
    _h[3] = (_h[3] + d) & 0xFFFFFFFF;
    _h[4] = (_h[4] + e) & 0xFFFFFFFF;
    _h[5] = (_h[5] + f) & 0xFFFFFFFF;
    _h[6] = (_h[6] + g) & 0xFFFFFFFF;
    _h[7] = (_h[7] + h) & 0xFFFFFFFF;
  }

  String digestHex() {
    final bitLen = _totalBytes * 8;
    _buffer[_bufLen++] = 0x80;
    if (_bufLen > 56) {
      while (_bufLen < 64) {
        _buffer[_bufLen++] = 0;
      }
      _processBlock(_buffer, 0);
      _bufLen = 0;
    }
    while (_bufLen < 56) {
      _buffer[_bufLen++] = 0;
    }
    // 64-bit big-endian bit length
    final high = (bitLen ~/ 0x100000000) & 0xFFFFFFFF;
    final low = bitLen & 0xFFFFFFFF;
    _buffer[56] = (high >>> 24) & 0xFF;
    _buffer[57] = (high >>> 16) & 0xFF;
    _buffer[58] = (high >>> 8) & 0xFF;
    _buffer[59] = high & 0xFF;
    _buffer[60] = (low >>> 24) & 0xFF;
    _buffer[61] = (low >>> 16) & 0xFF;
    _buffer[62] = (low >>> 8) & 0xFF;
    _buffer[63] = low & 0xFF;
    _processBlock(_buffer, 0);

    final sb = StringBuffer();
    for (int i = 0; i < 8; i++) {
      sb.write(_h[i].toRadixString(16).padLeft(8, '0'));
    }
    return sb.toString();
  }

  /// Computes lowercase 64-char SHA-256 hex digest for in-memory bytes.
  static String hashBytes(List<int> data) {
    final hasher = Sha256Hasher();
    hasher.add(data);
    return hasher.digestHex();
  }

  /// Streams [filePath] in 64 KB chunks inside a background Isolate and returns its SHA-256 hex.
  /// Returns null if the file does not exist or cannot be read.
  static Future<String?> hashFileAsync(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) return null;
    try {
      return await Isolate.run(() => _hashFileSync(trimmed));
    } catch (_) {
      return null;
    }
  }

  static String? _hashFileSync(String path) {
    final file = File(path);
    if (!file.existsSync()) return null;
    final raf = file.openSync(mode: FileMode.read);
    try {
      final hasher = Sha256Hasher();
      final buf = Uint8List(65536);
      while (true) {
        final read = raf.readIntoSync(buf);
        if (read <= 0) break;
        if (read == buf.length) {
          hasher.add(buf);
        } else {
          hasher.add(Uint8List.sublistView(buf, 0, read));
        }
      }
      return hasher.digestHex();
    } finally {
      raf.closeSync();
    }
  }
}
