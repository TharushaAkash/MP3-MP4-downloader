class FriendlyError {
  final String title;
  final String userMessage;
  final String technicalMessage;
  final String? hint;

  const FriendlyError({
    required this.title,
    required this.userMessage,
    required this.technicalMessage,
    this.hint,
  });
}

/// Translates raw technical exceptions (network, yt-dlp, firewall, Bluetooth,
/// HTTP status codes, storage permissions) into clear human-friendly messages
/// while preserving the exact technical error for developers.
class AppErrorFormatter {
  static FriendlyError format(
    Object error, {
    String? contextHint,
    String? technicalOverride,
  }) {
    final raw = (technicalOverride != null && technicalOverride.trim().isNotEmpty)
        ? technicalOverride.trim()
        : error.toString().trim();
    final cleaned = raw.replaceFirst(RegExp(r'^(Exception|StateError|FormatException):\s*'), '').trim();
    final lower = cleaned.toLowerCase();

    // 1. Pairing PIN / Unpaired device errors
    if (lower.contains('incorrect pin') || lower.contains('wrong pin')) {
      return FriendlyError(
        title: 'Incorrect Pairing PIN',
        userMessage: 'The 6-digit PIN entered on the other device did not match. Please try pairing again and enter the exact PIN shown.',
        technicalMessage: raw,
        hint: 'Make sure both devices have VeloGrab open during pairing.',
      );
    }
    if (lower.contains('not paired') || lower.contains('re-pair')) {
      return FriendlyError(
        title: 'Device Not Paired Yet',
        userMessage: 'You need to establish a one-time PIN pairing connection with this device before transferring files.',
        technicalMessage: raw,
        hint: 'Tap "Pair New Device" in Quick Radar and enter the 6-digit PIN on the receiving device.',
      );
    }
    if (lower.contains('pairing mode is disabled')) {
      return FriendlyError(
        title: 'Pairing Mode Is Off',
        userMessage: 'The receiving device is not currently accepting new pairing requests.',
        technicalMessage: raw,
        hint: 'Turn ON "Allow New Pairing" inside Quick Radar Receive on the other device.',
      );
    }

    // 2. Transfer explicitly declined / rejected by user
    if (lower.contains('declined') || lower.contains('rejected by')) {
      return FriendlyError(
        title: 'Transfer Declined',
        userMessage: 'The receiving device declined your transfer request.',
        technicalMessage: raw,
        hint: 'Ask the other person to tap Accept when the Quick Radar prompt appears.',
      );
    }

    // 2. Session expired / invalid key / unauthorized
    if (lower.contains('401') ||
        lower.contains('403') ||
        lower.contains('unauthorized') ||
        lower.contains('invalid key') ||
        lower.contains('invalid token') ||
        lower.contains('expired')) {
      return FriendlyError(
        title: 'Session Expired or Unauthorized',
        userMessage: 'This sharing session or security token has expired or is no longer valid.',
        technicalMessage: raw,
        hint: 'Generate a fresh QR code or restart Quick Radar on the receiving device.',
      );
    }

    // 3. Bluetooth specific issues
    if (lower.contains('bluetooth') ||
        lower.contains('rfcomm') ||
        lower.contains('bt_') ||
        lower.contains('af_bth') ||
        lower.contains('bth_addr')) {
      if (lower.contains('permission') || lower.contains('denied')) {
        return FriendlyError(
          title: 'Bluetooth Permission Needed',
          userMessage: 'VeloGrab needs Bluetooth permission to discover and transfer files to nearby devices.',
          technicalMessage: raw,
          hint: 'Allow Nearby Devices / Bluetooth permission when prompted or in system Settings.',
        );
      }
      if (lower.contains('disabled') || lower.contains('turned off') || lower.contains('not enabled')) {
        return FriendlyError(
          title: 'Bluetooth Is Turned Off',
          userMessage: 'Please turn on Bluetooth on both devices to use offline Bluetooth Quick Share.',
          technicalMessage: raw,
          hint: 'You can also use Fast Wi-Fi / Hotspot Radar for up to 50x faster transfers.',
        );
      }
      if (lower.contains('not supported') || lower.contains('no bluetooth')) {
        return FriendlyError(
          title: 'Bluetooth Not Available',
          userMessage: 'This device does not have an active Bluetooth adapter available.',
          technicalMessage: raw,
          hint: 'Use Fast Wi-Fi / Hotspot Radar or QR Share instead.',
        );
      }
      return FriendlyError(
        title: 'Bluetooth Connection Failed',
        userMessage: 'Could not connect to the target device over Bluetooth. Make sure Quick Radar Receive is turned ON on the other device and both devices are paired in Bluetooth settings.',
        technicalMessage: raw,
        hint: 'Tip: Pair your phone and PC once in Windows/Android Bluetooth settings for instant offline transfers.',
      );
    }

    // 4. Local Wi-Fi / Hotspot / Firewall unreachable
    if (lower.contains('no active wi-fi') ||
        lower.contains('no active local') ||
        lower.contains('local network ip')) {
      return FriendlyError(
        title: 'No Wi-Fi or Hotspot Detected',
        userMessage: 'Your device is not connected to a local Wi-Fi network or Mobile Hotspot.',
        technicalMessage: raw,
        hint: 'Connect both devices to the same Wi-Fi/Hotspot, or switch to Bluetooth Quick Radar.',
      );
    }

    if (lower.contains('connection refused') ||
        lower.contains('timed out') ||
        lower.contains('timeoutexception') ||
        lower.contains('could not reach') ||
        lower.contains('no route to host') ||
        lower.contains('network is unreachable') ||
        lower.contains('host unreachable') ||
        lower.contains('socketexception')) {
      final isShareCtx = (contextHint ?? '').toLowerCase().contains('share') ||
          (contextHint ?? '').toLowerCase().contains('beam') ||
          (contextHint ?? '').toLowerCase().contains('radar') ||
          lower.contains('4739') ||
          lower.contains('beam') ||
          lower.contains('pc');
      if (isShareCtx) {
        return FriendlyError(
          title: 'Could Not Reach Device',
          userMessage: 'Unable to connect to the other device right now. Make sure the receiving screen is still open and both devices are on the same Wi-Fi or Hotspot.',
          technicalMessage: raw,
          hint: 'On Windows PC, tap the yellow "Allow Firewall" button once and verify the matching Wi-Fi/Hotspot IP chip is selected.',
        );
      }
      if (lower.contains('failed host lookup') || lower.contains('nodename nor servname')) {
        return FriendlyError(
          title: 'No Internet Connection',
          userMessage: 'Unable to reach the website. Please check your internet connection and try again.',
          technicalMessage: raw,
          hint: 'Verify Wi-Fi or mobile data is active and the link is spelled correctly.',
        );
      }
      return FriendlyError(
        title: 'Connection Timed Out',
        userMessage: 'The server took too long to respond or the network connection dropped.',
        technicalMessage: raw,
        hint: 'Check your connection and tap Retry.',
      );
    }

    // 5. Private / Login / Cookies / Age-gated / Instagram / Facebook
    if (lower.contains('login required') ||
        lower.contains('sign in') ||
        lower.contains('private video') ||
        lower.contains('certain audience') ||
        lower.contains('cookies') ||
        lower.contains('age-restricted') ||
        lower.contains('authentication') ||
        lower.contains('not available to everyone')) {
      return FriendlyError(
        title: 'Login or Cookies Required',
        userMessage: 'This video is private or restricted by the website and requires an account login to access.',
        technicalMessage: raw,
        hint: 'Go to Settings → Cookies / Social Login (or import cookies.txt), then try extracting again.',
      );
    }

    // 6. Rate limiting / too large
    if (lower.contains('429') || lower.contains('too many requests')) {
      return FriendlyError(
        title: 'Too Many Requests',
        userMessage: 'Please wait a few seconds before trying again.',
        technicalMessage: raw,
      );
    }
    if (lower.contains('413') || lower.contains('too large') || lower.contains('256 kb')) {
      return FriendlyError(
        title: 'Item Too Large',
        userMessage: 'This text or request exceeds the maximum allowed size limit.',
        technicalMessage: raw,
        hint: 'For large text or data, save it as a file and transfer it via File Share.',
      );
    }

    // 7. Unsupported URL / no formats
    if (lower.contains('unsupported url') ||
        lower.contains('no video formats') ||
        lower.contains('unable to extract') ||
        lower.contains('invalid url') ||
        lower.contains('paste a valid')) {
      return FriendlyError(
        title: 'Could Not Extract This Link',
        userMessage: 'This page could not be extracted directly. It may not contain a standard public video stream.',
        technicalMessage: raw,
        hint: 'Try opening the page with the built-in Web Sniffer or the VeloGrab Browser Extension.',
      );
    }

    // 8. File missing / permission denied
    if (lower.contains('file not found') ||
        lower.contains('no such file') ||
        lower.contains('pathnotfoundexception') ||
        lower.contains('cannot find the file')) {
      return FriendlyError(
        title: 'File Not Found',
        userMessage: 'The selected file could not be found. It may have been moved or deleted.',
        technicalMessage: raw,
      );
    }
    if (lower.contains('access is denied') ||
        lower.contains('permission denied') ||
        lower.contains('eacces') ||
        lower.contains('eperm')) {
      return FriendlyError(
        title: 'Storage Permission Denied',
        userMessage: 'VeloGrab does not have permission to read or save to that folder.',
        technicalMessage: raw,
        hint: 'Choose a writable download folder in Settings or grant storage access.',
      );
    }

    // 9. HTTP 404 / 500
    if (lower.contains('http 404') || lower.contains('404 not found')) {
      return FriendlyError(
        title: 'Session Closed or Not Found',
        userMessage: 'The sender or receiver closed the session, or the requested item is no longer available.',
        technicalMessage: raw,
      );
    }
    if (lower.contains('http 500') || lower.contains('internal server error')) {
      return FriendlyError(
        title: 'Receiver Encountered an Error',
        userMessage: 'The receiving device could not save the incoming file. Check available disk space and folder permissions.',
        technicalMessage: raw,
      );
    }

    // 10. Clean general fallback
    final shortSummary = cleaned.length > 160 ? '${cleaned.substring(0, 157)}...' : cleaned;
    return FriendlyError(
      title: contextHint != null && contextHint.trim().isNotEmpty
          ? '$contextHint Failed'
          : 'Action Could Not Complete',
      userMessage: shortSummary.isNotEmpty
          ? shortSummary
          : 'An unexpected error occurred while processing your request. Please try again.',
      technicalMessage: raw.isNotEmpty ? raw : 'Unknown error',
      hint: 'Switch to Technical view below to inspect or copy the exact error details.',
    );
  }
}
