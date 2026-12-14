import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../l10n/app_strings.dart';
import 'app_theme.dart';

/// Holds all in-page GlobalKey anchors so the Spotlight Walkthrough can
/// automatically switch tabs, scroll to any card, and highlight exact controls.
class TourAnchors {
  // Tab 0 — Extract
  final GlobalKey extractDockKey = GlobalKey();

  // Tab 1 — Downloads
  final GlobalKey downloadsHeaderActionsKey = GlobalKey();
  final GlobalKey downloadsFiltersKey = GlobalKey();

  // Tab 2 — VeloShare
  final GlobalKey shareModeTabsKey = GlobalKey();
  final GlobalKey shareMethodCardKey = GlobalKey();

  // Tab 3 — Watchlist
  final GlobalKey watchlistFollowCardKey = GlobalKey();

  // Tab 4 — Settings (in-page deep walkthrough)
  final GlobalKey settingsAppearanceKey = GlobalKey();
  final GlobalKey settingsPerformanceKey = GlobalKey();
  final GlobalKey settingsVaultKey = GlobalKey();
  final GlobalKey settingsBridgeTokenKey = GlobalKey();
  final GlobalKey settingsCookiesKey = GlobalKey();
  final GlobalKey settingsFolderKey = GlobalKey();
  final GlobalKey settingsEngineYtDlpKey = GlobalKey();
}

class TourStepItem {
  final GlobalKey targetKey;
  final IconData icon;
  final Color accent;
  final String section;
  final String title;
  final String description;
  final String tip;
  final int targetTab;

  const TourStepItem({
    required this.targetKey,
    required this.icon,
    required this.accent,
    required this.section,
    required this.title,
    required this.description,
    required this.tip,
    required this.targetTab,
  });
}

/// Interactive Multi-Page Walkthrough Guide with punched-out spotlight box,
/// automatic tab switching, smooth Scrollable.ensureVisible scrolling,
/// morphing highlight frame, bouncing neon arrow, and Next/Back/Skip controls.
/// Optimized for 60/120 FPS on both Windows Desktop and Android Mobile.
class VeloSpotlightTour extends StatefulWidget {
  final List<TourStepItem> steps;
  final ValueChanged<int>? onSwitchTab;
  final VoidCallback onFinish;

  const VeloSpotlightTour({
    super.key,
    required this.steps,
    this.onSwitchTab,
    required this.onFinish,
  });

  /// Full interactive walkthrough covering controls INSIDE Extract, Downloads,
  /// VeloShare, Watchlist, and deep inside Settings (Auth Token, Cookies, Folder, yt-dlp Update).
  static List<TourStepItem> buildFullSteps(
    TourAnchors a, {
    bool? isDesktopOverride,
  }) {
    final lang = AppStrings.current;
    final isDesktop = isDesktopOverride ?? (!Platform.isAndroid && !Platform.isIOS);

    if (lang == AppLanguage.si) {
      return _buildSinhalaSteps(a, isDesktop: isDesktop);
    }
    if (lang == AppLanguage.ta) {
      return _buildTamilSteps(a, isDesktop: isDesktop);
    }
    return _buildEnglishSteps(a, isDesktop: isDesktop);
  }

  /// Returns only the in-page steps for the currently active tab (falls back to full tour).
  static List<TourStepItem> buildPageSteps(
    TourAnchors a,
    int tabIndex, {
    bool? isDesktopOverride,
  }) {
    final all = buildFullSteps(a, isDesktopOverride: isDesktopOverride);
    final filtered = all.where((s) => s.targetTab == tabIndex).toList();
    return filtered.isEmpty ? all : filtered;
  }

  static List<TourStepItem> _buildEnglishSteps(TourAnchors a, {required bool isDesktop}) {
    return [
      // --- TAB 0: EXTRACT ---
      TourStepItem(
        targetKey: a.extractDockKey,
        icon: Icons.auto_awesome_rounded,
        accent: AppTheme.primary,
        targetTab: 0,
        section: 'Extract',
        title: 'Paste Links, Playlists & Grab HD/MP3',
        description:
            'Paste any YouTube, Facebook, Instagram, or web URL here and press Extract. You can pick 4K/1080p MP4, 320 kbps MP3, batch-select YouTube playlist videos, or schedule a download time.',
        tip: 'Stuck on a protected stream? Tap Browser Sniff (HD) or Scan QR right inside this dock.',
      ),

      // --- TAB 1: DOWNLOADS ---
      TourStepItem(
        targetKey: a.downloadsHeaderActionsKey,
        icon: Icons.shield_rounded,
        accent: const Color(0xFFA855F7),
        targetTab: 1,
        section: 'Downloads',
        title: 'Private Vault, Wi-Fi Beam & Folder',
        description:
            'Open Private Vault to view PIN/Fingerprint-hidden downloads separately from normal history. Use Receive / Send to PC to beam completed files over local Wi-Fi with zero internet data.',
        tip: 'Every finished file is automatically verified with a SHA-256 checksum ("Verified" badge).',
      ),
      TourStepItem(
        targetKey: a.downloadsFiltersKey,
        icon: Icons.filter_alt_rounded,
        accent: AppTheme.emerald,
        targetTab: 1,
        section: 'Downloads',
        title: 'Live Queue, Pause/Resume & Filters',
        description:
            'Filter tasks by Downloading, Paused, Completed, Cancelled, or Failed. Pause any active download and resume it later without losing progress.',
        tip: 'Tap any completed item to play, inspect its SHA-256 hash, or beam it directly to another device.',
      ),

      // --- TAB 2: VELOSHARE ---
      TourStepItem(
        targetKey: a.shareModeTabsKey,
        icon: Icons.swap_horiz_rounded,
        accent: AppTheme.cyan,
        targetTab: 2,
        section: 'VeloShare',
        title: 'Send Files & Clipboard Between PC & Phone',
        description:
            'Use Send to share files or clipboard text (drag & drop or right-click any file on Windows). Use Receive to pull incoming files into /VeloShare with instant inline image & text previews.',
        tip: 'Interrupted transfer? Resumable .part recovery picks up right where it stopped!',
      ),
      TourStepItem(
        targetKey: a.shareMethodCardKey,
        icon: Icons.radar_rounded,
        accent: AppTheme.secondary,
        targetTab: 2,
        section: 'VeloShare',
        title: 'QR Share vs Auto-Live Quick Radar',
        description:
            'Choose QR Share for instant 1-time camera scans, or switch to Quick Radar to send directly to paired VeloGrab devices over high-speed Wi-Fi/Hotspot (or Bluetooth fallback).',
        tip: 'Pair once using a 6-digit PIN — paired devices appear on Radar automatically whenever VeloGrab is open.',
      ),

      // --- TAB 3: WATCHLIST ---
      TourStepItem(
        targetKey: a.watchlistFollowCardKey,
        icon: Icons.subscriptions_rounded,
        accent: AppTheme.amber,
        targetTab: 3,
        section: 'Watchlist',
        title: 'Follow Channels & Auto-Detect New Videos',
        description:
            'Paste any YouTube @channel or playlist link and tap Follow. VeloGrab checks for new uploads, marks them with glowing NEW badges, and lets you Quick Grab them in your preferred quality.',
        tip: 'Tap Check All anytime to refresh every followed creator in one click.',
      ),

      // --- TAB 4: SETTINGS (DEEP WALKTHROUGH) ---
      TourStepItem(
        targetKey: a.settingsAppearanceKey,
        icon: Icons.translate_rounded,
        accent: AppTheme.cyan,
        targetTab: 4,
        section: 'Settings',
        title: 'Light / Dark Mode & Multi-Language',
        description:
            'Switch smoothly between Dark, Light, or System theme and change the entire app interface instantly between English, Sinhala (සිංහල), and Tamil (தமிழ்).',
        tip: isDesktop
            ? 'You can also toggle Light/Dark mode anytime from the sun/moon icon in the bottom-left sidebar.'
            : 'All labels, tabs, and this interactive guide update automatically when you switch language.',
      ),
      TourStepItem(
        targetKey: a.settingsPerformanceKey,
        icon: Icons.speed_rounded,
        accent: AppTheme.primary,
        targetTab: 4,
        section: 'Settings',
        title: 'Download Speed Limit & MP3 Cover Art',
        description:
            'Set how many files download simultaneously (1–4), cap download bandwidth (1–20 MB/s or Unlimited) so browsing stays fast, and toggle automatic MP3 Cover Art & ID3 music tags.',
        tip: 'Keep "Embed MP3 Cover Art & Music Tags" ON so album art & artist names appear in your music player.',
      ),
      TourStepItem(
        targetKey: a.settingsVaultKey,
        icon: Icons.lock_rounded,
        accent: const Color(0xFFA855F7),
        targetTab: 4,
        section: 'Settings',
        title: 'Private Vault PIN, Auto-Lock & Biometrics',
        description:
            'Create or change your 4–6 digit Private Vault PIN, choose when the vault auto-locks (on tab leave, 1 min, 5 min, or minimize), and enable Fingerprint/Face unlock on Android.',
        tip: 'Turn on Smart Auto-Vault to automatically pre-select Private Vault for sensitive links.',
      ),
      if (isDesktop)
        TourStepItem(
          targetKey: a.settingsBridgeTokenKey,
          icon: Icons.vpn_key_rounded,
          accent: AppTheme.emerald,
          targetTab: 4,
          section: 'Settings • Security',
          title: 'Browser Extension Auth Token (X-VeloGrab-Token)',
          description:
              'This secret token secures the local Chrome/Edge/Brave Extension bridge (127.0.0.1:47391) so random websites cannot send unauthorized links to VeloGrab. Click Copy Token and paste it once inside the VeloGrab browser extension settings.',
          tip: 'Suspect a leak? Click "Revoke & Regenerate" to instantly invalidate the old key and issue a new one.',
        ),
      TourStepItem(
        targetKey: a.settingsCookiesKey,
        icon: Icons.cookie_rounded,
        accent: const Color(0xFFE1306C),
        targetTab: 4,
        section: 'Settings • Social',
        title: 'Instagram & Social Login Cookies',
        description: isDesktop
            ? 'To download Instagram Reels or login-protected videos, pick your logged-in browser (Firefox, Edge, Chrome, Brave) or import a Netscape cookies.txt file. Cookies never leave your PC.'
            : 'Tap Connect Instagram to sign in locally, or tap Import cookies.txt (exported from desktop) to unlock Instagram Reels and login-walled HD videos.',
        tip: 'If Instagram asks for CAPTCHA on mobile WebView, exporting cookies.txt from PC and importing it here works reliably!',
      ),
      TourStepItem(
        targetKey: a.settingsFolderKey,
        icon: Icons.folder_special_rounded,
        accent: AppTheme.cyan,
        targetTab: 4,
        section: 'Settings • Storage',
        title: 'Default Download Location & Auto-Sorting',
        description:
            'Choose where VeloGrab saves your media. Files are automatically organized into /Video, /Audio, and /VeloShare subfolders so your storage stays clean.',
        tip: 'You can also override the save folder for a single video right on the Extract format screen.',
      ),
      TourStepItem(
        targetKey: a.settingsEngineYtDlpKey,
        icon: Icons.system_update_alt_rounded,
        accent: AppTheme.amber,
        targetTab: 4,
        section: 'Settings • Engine',
        title: 'Updating yt-dlp & Repairing Engine Tools',
        description:
            'yt-dlp is the extraction engine powering YouTube, Instagram, Facebook & 1000+ sites. Whenever a website changes and extraction fails, click "Update yt-dlp (Stable)" — or try "Nightly" for same-day fixes!',
        tip: isDesktop
            ? 'If FFmpeg or Deno shows "Not installed", click "Auto-Install / Repair Tools". Closing the app (X) keeps it running in the System Tray!'
            : 'Update yt-dlp regularly from here to keep HD & MP3 extraction working smoothly without waiting for an app update.',
      ),
    ];
  }

  static List<TourStepItem> _buildSinhalaSteps(TourAnchors a, {required bool isDesktop}) {
    return [
      TourStepItem(
        targetKey: a.extractDockKey,
        icon: Icons.auto_awesome_rounded,
        accent: AppTheme.primary,
        targetTab: 0,
        section: 'Extract',
        title: 'වීඩියෝ, ප්ලේලිස්ට් සහ MP3 Extract කරන්න',
        description:
            'YouTube, Facebook, Instagram හෝ ඕනෑම වෙබ් ලින්ක් එකක් මෙතැන අලවා Extract ඔබන්න. 4K/1080p වීඩියෝ, 320 kbps MP3, ප්ලේලිස්ට් select කිරීම සහ බාගත වේලාව Schedule කිරීම මෙතැනින් කළ හැක.',
        tip: 'වීඩියෝවක් extract නොවුනොත් මෙතැනම ඇති Browser Sniff (HD) හෝ Scan QR භාවිතා කරන්න.',
      ),
      TourStepItem(
        targetKey: a.downloadsHeaderActionsKey,
        icon: Icons.shield_rounded,
        accent: const Color(0xFFA855F7),
        targetTab: 1,
        section: 'Downloads',
        title: 'Private Vault, Wi-Fi Beam සහ ෆෝල්ඩරය',
        description:
            'PIN/Fingerprint ආරක්ෂිත Private Vault විවෘත කර රහස්‍ය බාගත කිරීම් වෙනම බලන්න. Receive / Send to PC මගින් අන්තර්ජාල දත්ත නොමැතිව ගොනු Wi-Fi හරහා යවන්න.',
        tip: 'බාගත අවසන් වූ සෑම ගොනුවක්ම ස්වයංක්‍රීයව SHA-256 (Verified) මගින් පරීක්ෂා කෙරේ.',
      ),
      TourStepItem(
        targetKey: a.downloadsFiltersKey,
        icon: Icons.filter_alt_rounded,
        accent: AppTheme.emerald,
        targetTab: 1,
        section: 'Downloads',
        title: 'Pause/Resume සහ බාගත පෙරහන් (Filters)',
        description:
            'Downloading, Paused, Completed, Cancelled සහ Failed ලෙස වෙන් කර බලන්න. ඕනෑම බාගත කිරීමක් Pause කර පසුව නැවත Resume කළ හැක.',
        tip: 'අවසන් වූ ගොනුවක් මත ක්ලික් කර ධාවනය කිරීමට හෝ SHA-256 කේතය බැලීමට හැක.',
      ),
      TourStepItem(
        targetKey: a.shareModeTabsKey,
        icon: Icons.swap_horiz_rounded,
        accent: AppTheme.cyan,
        targetTab: 2,
        section: 'VeloShare',
        title: 'PC සහ දුරකථනය අතර ගොනු සහ Clipboard හුවමාරුව',
        description:
            'Send මගින් ගොනු හෝ පසුරු පුවරු පෙළ (Clipboard) යවන්න. Receive මගින් ලැබෙන ගොනු /VeloShare ෆෝල්ඩරයට සුරැකී ඡායාරූප/පෙළ එතැනම Preview කර බලන්න.',
        tip: 'ගොනුවක් මගදී බිඳ වැටුනොත් Resume මගින් නැවතුනු තැනින්ම ඉදිරියට ගත හැක!',
      ),
      TourStepItem(
        targetKey: a.shareMethodCardKey,
        icon: Icons.radar_rounded,
        accent: AppTheme.secondary,
        targetTab: 2,
        section: 'VeloShare',
        title: 'QR Share හෝ ස්වයංක්‍රීය Quick Radar තෝරන්න',
        description:
            'ක්ෂණික QR කේත හුවමාරුව සඳහා QR Share ද, එක් වරක් Pair කළ උපාංග වෙත කෙලින්ම යැවීමට Quick Radar ද මෙතැනින් මාරු කරන්න.',
        tip: 'අංක 6 PIN එකෙන් එක් වරක් Pair කළ පසු VeloGrab විවෘත කළ සැණින් රේඩාර් හි ස්වයංක්‍රීයව පෙනේ.',
      ),
      TourStepItem(
        targetKey: a.watchlistFollowCardKey,
        icon: Icons.subscriptions_rounded,
        accent: AppTheme.amber,
        targetTab: 3,
        section: 'Watchlist',
        title: 'නාලිකා Follow කර අලුත් වීඩියෝ ස්වයංක්‍රීයව අල්ලාගන්න',
        description:
            'YouTube @channel හෝ ප්ලේලිස්ට් ලින්ක් එක අලවා Follow ඔබන්න. අලුත් වීඩියෝ ආව ගමන් NEW ලෙස පෙන්වා එක් ක්ලික් එකකින් Quick Grab කළ හැක.',
        tip: 'Check All ඔබා සියලුම නාලිකා එකවර පරීක්ෂා කළ හැක.',
      ),
      TourStepItem(
        targetKey: a.settingsAppearanceKey,
        icon: Icons.translate_rounded,
        accent: AppTheme.cyan,
        targetTab: 4,
        section: 'සැකසුම්',
        title: 'Light / Dark තේමාව සහ භාෂාව වෙනස් කිරීම',
        description:
            'Dark, Light හෝ System තේමාව තෝරන්න. සම්පූර්ණ යෙදුමම ඉංග්‍රීසි, සිංහල හෝ දෙමළ භාෂාවට ක්ෂණිකව මාරු කළ හැක.',
        tip: 'භාෂාව මාරු කළ විට මෙම මාර්ගෝපදේශයද ස්වයංක්‍රීයව එම භාෂාවෙන් පෙන්වයි.',
      ),
      TourStepItem(
        targetKey: a.settingsPerformanceKey,
        icon: Icons.speed_rounded,
        accent: AppTheme.primary,
        targetTab: 4,
        section: 'සැකසුම්',
        title: 'වේග සීමාව සහ MP3 Cover Art',
        description:
            'එකවර බාගත වන ගොනු ගණන (1–4), අන්තර්ජාල වේග සීමාව (Speed Limit) සහ MP3 ගීත වලට ස්වයංක්‍රීයව ඇල්බම් පින්තූර සහ ID3 ටැග් එක් කිරීම පාලනය කරන්න.',
        tip: 'MP3 Cover Art ON කර තැබීමෙන් ඔබේ Music Player හි ගීත පින්තූර ලස්සනට පෙනේ.',
      ),
      TourStepItem(
        targetKey: a.settingsVaultKey,
        icon: Icons.lock_rounded,
        accent: const Color(0xFFA855F7),
        targetTab: 4,
        section: 'සැකසුම්',
        title: 'Private Vault PIN, Auto-Lock සහ Biometrics',
        description:
            'අංක 4–6 PIN එකක් සකසන්න, ටැබ් එකෙන් පිටවන විට හෝ මිනිත්තු 1/5 කින් ස්වයංක්‍රීයව Lock වන ලෙස සකසන්න, සහ Android හි Fingerprint Unlock ක්‍රියාත්මක කරන්න.',
        tip: 'Smart Auto-Vault ON කළ විට අවශ්‍ය ලින්ක් ස්වයංක්‍රීයව Private Vault වෙත යොමු වේ.',
      ),
      if (isDesktop)
        TourStepItem(
          targetKey: a.settingsBridgeTokenKey,
          icon: Icons.vpn_key_rounded,
          accent: AppTheme.emerald,
          targetTab: 4,
          section: 'සැකසුම් • ආරක්ෂාව',
          title: 'Browser Extension ආරක්ෂක Token (X-VeloGrab-Token)',
          description:
              'මෙම රහස් Token එක Chrome/Edge/Brave Extension එක සහ PC යෙදුම අතර (127.0.0.1:47391) ආරක්ෂිතව සම්බන්ධ කරයි — අනවසර වෙබ් අඩවි වලින් ලින්ක් එවීම වළක්වයි. "Copy Token" ඔබා Extension සැකසුම් තුළ එක් වරක් Paste කරන්න.',
          tip: 'Token එක අලුත් කිරීමට අවශ්‍ය නම් "Revoke & Regenerate" ඔබා නව Token එකක් ක්ෂණිකව සාදන්න.',
        ),
      TourStepItem(
        targetKey: a.settingsCookiesKey,
        icon: Icons.cookie_rounded,
        accent: const Color(0xFFE1306C),
        targetTab: 4,
        section: 'සැකසුම් • සමාජ ජාල',
        title: 'Instagram සහ Login Cookies සම්බන්ධ කිරීම',
        description: isDesktop
            ? 'Instagram Reels සහ Login අවශ්‍ය වීඩියෝ සඳහා ඔබගේ බ්‍රව්සරය (Chrome/Edge/Firefox) තෝරන්න හෝ cookies.txt ගොනුවක් Import කරන්න. Cookies ඔබේ පරිගණකයේම ආරක්ෂිතව පවතී.'
            : 'Instagram Reels බාගත කිරීමට Connect Instagram මගින් පිවිසෙන්න, නැතහොත් PC එකෙන් ලබාගත් cookies.txt ගොනුවක් Import cookies.txt මගින් එක් කරන්න.',
        tip: 'ජංගම දුරකථනයේ Instagram CAPTCHA ගැටලුවක් ආවොත් cookies.txt Import කිරීම 100% සාර්ථකයි!',
      ),
      TourStepItem(
        targetKey: a.settingsFolderKey,
        icon: Icons.folder_special_rounded,
        accent: AppTheme.cyan,
        targetTab: 4,
        section: 'සැකසුම් • ගබඩාව',
        title: 'ප්‍රධාන බාගත ෆෝල්ඩරය (Auto-Sort)',
        description:
            'ගොනු සුරැකෙන ප්‍රධාන ෆෝල්ඩරය තෝරන්න. වීඩියෝ /Video ලෙසද, MP3 /Audio ලෙසද, VeloShare ගොනු /VeloShare ලෙසද ස්වයංක්‍රීයව වර්ගීකරණය වේ.',
        tip: 'අවශ්‍ය නම් එක් වීඩියෝවකට පමණක් Extract තිරයේදී වෙනම ෆෝල්ඩරයක් තේරිය හැක.',
      ),
      TourStepItem(
        targetKey: a.settingsEngineYtDlpKey,
        icon: Icons.system_update_alt_rounded,
        accent: AppTheme.amber,
        targetTab: 4,
        section: 'සැකසුම් • Engine',
        title: 'yt-dlp Update කිරීම සහ මෙවලම් Repair කිරීම',
        description:
            'YouTube, Instagram, Facebook ඇතුළු වෙබ් අඩවි වලින් වීඩියෝ extract කරන්නේ yt-dlp එන්ජිම මගිනි. යම් වෙබ් අඩවියක් extract නොවුනොත් මෙතැනින් "Update yt-dlp (Stable)" හෝ නවතම "Nightly" ඔබා යාවත්කාලීන කරන්න!',
        tip: isDesktop
            ? 'FFmpeg/Deno නොමැති නම් "Auto-Install / Repair Tools" ඔබන්න. App එක Close (X) කළත් System Tray හි පසුබිමෙන් ක්‍රියාත්මක වේ!'
            : 'යෙදුම update නොකරම මෙතැනින් yt-dlp update කර නව වෙබ් අඩවි වෙනස්කම් වලට විසඳුම් ගන්න.',
      ),
    ];
  }

  static List<TourStepItem> _buildTamilSteps(TourAnchors a, {required bool isDesktop}) {
    return [
      TourStepItem(
        targetKey: a.extractDockKey,
        icon: Icons.auto_awesome_rounded,
        accent: AppTheme.primary,
        targetTab: 0,
        section: 'Extract',
        title: 'வீடியோ, பிளேலிஸ்ட் & MP3 பிரித்தெடுப்பு',
        description:
            'YouTube, Facebook, Instagram அல்லது இணைய இணைப்பை இங்கே ஒட்டி Extract அழுத்தவும். 4K வீடியோ, 320 kbps MP3, பிளேலிஸ்ட் தேர்வு & நேரமிடலைப் பயன்படுத்தலாம்.',
        tip: 'சிக்கலான தளங்களுக்கு Browser Sniff (HD) அல்லது Scan QR பயன்படுத்தவும்.',
      ),
      TourStepItem(
        targetKey: a.downloadsHeaderActionsKey,
        icon: Icons.shield_rounded,
        accent: const Color(0xFFA855F7),
        targetTab: 1,
        section: 'Downloads',
        title: 'Private Vault, Wi-Fi Beam & கோப்புறை',
        description:
            'PIN/கைரேகை பாதுகாக்கப்பட்ட Private Vault-ஐ இங்கிருந்து திறக்கவும். Receive / Send to PC மூலம் இணையத் தரவின்றி Wi-Fi வழியாக கோப்புகளைப் பகிரவும்.',
        tip: 'முடிந்த ஒவ்வொரு கோப்பும் தானாக SHA-256 (Verified) சரிபார்க்கப்படும்.',
      ),
      TourStepItem(
        targetKey: a.downloadsFiltersKey,
        icon: Icons.filter_alt_rounded,
        accent: AppTheme.emerald,
        targetTab: 1,
        section: 'Downloads',
        title: 'Pause/Resume & வடிகட்டிகள்',
        description:
            'Downloading, Paused, Completed, Cancelled, Failed என வடிகட்டவும். எந்த பதிவிறக்கத்தையும் நிறுத்தி மீண்டும் தொடரலாம்.',
        tip: 'முடிந்த கோப்பைத் தட்டி இயக்கலாம் அல்லது SHA-256 குறியீட்டைக் காணலாம்.',
      ),
      TourStepItem(
        targetKey: a.shareModeTabsKey,
        icon: Icons.swap_horiz_rounded,
        accent: AppTheme.cyan,
        targetTab: 2,
        section: 'VeloShare',
        title: 'PC & தொலைபேசி கோப்பு/கிளிப்போர்டு பகிர்வு',
        description:
            'Send மூலம் கோப்புகள் & கிளிப்போர்டு உரையை அனுப்பவும். Receive மூலம் /VeloShare-இல் கோப்புகளைப் பெற்று உடனடி முன்னோட்டம் பார்க்கவும்.',
        tip: 'இடையூறு ஏற்பட்டால் நிறுத்திய இடத்திலிருந்தே Resume செய்யலாம்!',
      ),
      TourStepItem(
        targetKey: a.shareMethodCardKey,
        icon: Icons.radar_rounded,
        accent: AppTheme.secondary,
        targetTab: 2,
        section: 'VeloShare',
        title: 'QR பகிர்வு & தானியங்கி Quick Radar',
        description:
            'உடனடி கேமரா ஸ்கேனுக்கு QR Share அல்லது இணைக்கப்பட்ட VeloGrab சாதனங்களுக்கு நேரடியாக அனுப்ப Quick Radar தேர்ந்தெடுக்கவும்.',
        tip: '6-இலக்க PIN மூலம் ஒருமுறை இணைத்தால் போதும் — செயலி திறந்ததும் தானாகத் தோன்றும்.',
      ),
      TourStepItem(
        targetKey: a.watchlistFollowCardKey,
        icon: Icons.subscriptions_rounded,
        accent: AppTheme.amber,
        targetTab: 3,
        section: 'Watchlist',
        title: 'சேனல்களைப் பின்தொடர்ந்து புதிய வீடியோக்களைப் பெறுங்கள்',
        description:
            'YouTube @channel அல்லது பிளேலிஸ்ட் இணைப்பை ஒட்டி Follow அழுத்தவும். புதிய வீடியோக்கள் NEW குறியுடன் தோன்றி ஒரே தட்டலில் பதிவிறக்கலாம்.',
        tip: 'Check All மூலம் அனைத்து சேனல்களையும் ஒரே நேரத்தில் புதுப்பிக்கவும்.',
      ),
      TourStepItem(
        targetKey: a.settingsAppearanceKey,
        icon: Icons.translate_rounded,
        accent: AppTheme.cyan,
        targetTab: 4,
        section: 'அமைப்புகள்',
        title: 'ஒளி / இருள் தீம் & பல மொழிகள்',
        description:
            'Dark, Light அல்லது System தீமைத் தேர்ந்தெடுத்து, முழு செயலியையும் ஆங்கிலம், சிங்களம் அல்லது தமிழ் மொழிக்கு உடனடியாக மாற்றலாம்.',
        tip: 'மொழி மாறும்போது இந்த வழிகாட்டியும் தானாக அந்த மொழியில் தோன்றும்.',
      ),
      TourStepItem(
        targetKey: a.settingsPerformanceKey,
        icon: Icons.speed_rounded,
        accent: AppTheme.primary,
        targetTab: 4,
        section: 'அமைப்புகள்',
        title: 'வேக வரம்பு & MP3 ஆல்பம் படம்',
        description:
            'ஒரே நேரத்தில் பதிவிறக்கும் கோப்புகள் (1–4), வேக வரம்பு மற்றும் MP3 கோப்புகளில் ஆல்பம் படம் & ID3 தகவலைச் சேர்ப்பதை இங்கே அமைக்கவும்.',
        tip: 'MP3 Cover Art-ஐ இயக்கினால் மியூசிக் பிளேயரில் பாடல் படங்கள் தெளிவாகத் தோன்றும்.',
      ),
      TourStepItem(
        targetKey: a.settingsVaultKey,
        icon: Icons.lock_rounded,
        accent: const Color(0xFFA855F7),
        targetTab: 4,
        section: 'அமைப்புகள்',
        title: 'Private Vault PIN, Auto-Lock & கைரேகை',
        description:
            '4–6 இலக்க Vault PIN அமைக்கவும், தானியங்கி பூட்டு நேரத்தைத் தேர்ந்தெடுக்கவும், Android-இல் கைரேகை/முக அங்கீகாரத்தை இயக்கவும்.',
        tip: 'Smart Auto-Vault தேவையான இணைப்புகளைத் தானாக Private Vault-இல் சேமிக்கும்.',
      ),
      if (isDesktop)
        TourStepItem(
          targetKey: a.settingsBridgeTokenKey,
          icon: Icons.vpn_key_rounded,
          accent: AppTheme.emerald,
          targetTab: 4,
          section: 'அமைப்புகள் • பாதுகாப்பு',
          title: 'Browser Extension பாதுகாப்பு Token (X-VeloGrab-Token)',
          description:
              'இந்த ரகசிய Token உங்கள் Chrome/Edge/Brave Extension-ஐ (127.0.0.1:47391) பாதுகாக்கிறது — அங்கீகரிக்கப்படாத தளங்கள் இணைப்புகளை அனுப்புவதைத் தடுக்கிறது. Copy Token அழுத்தி Extension அமைப்பில் ஒருமுறை ஒட்டவும்.',
          tip: 'புதிய சாவி தேவைப்பட்டால் "Revoke & Regenerate" அழுத்தி உடனே மாற்றலாம்.',
        ),
      TourStepItem(
        targetKey: a.settingsCookiesKey,
        icon: Icons.cookie_rounded,
        accent: const Color(0xFFE1306C),
        targetTab: 4,
        section: 'அமைப்புகள் • சமூக தளங்கள்',
        title: 'Instagram & உள்நுழைவு Cookies',
        description: isDesktop
            ? 'Instagram Reels மற்றும் உள்நுழைவு தேவைப்படும் வீடியோக்களுக்கு உங்கள் உலாவியைத் தேர்ந்தெடுக்கவும் அல்லது cookies.txt கோப்பை இறக்குமதி செய்யவும்.'
            : 'Instagram Reels பதிவிறக்க Connect Instagram மூலம் உள்நுழையவும் அல்லது PC-யிலிருந்து cookies.txt கோப்பை Import செய்யவும்.',
        tip: 'மொபைலில் CAPTCHA சிக்கல் வந்தால் cookies.txt இறக்குமதி 100% வேலை செய்யும்!',
      ),
      TourStepItem(
        targetKey: a.settingsFolderKey,
        icon: Icons.folder_special_rounded,
        accent: AppTheme.cyan,
        targetTab: 4,
        section: 'அமைப்புகள் • சேமிப்பு',
        title: 'முதன்மை பதிவிறக்க கோப்புறை',
        description:
            'கோப்புகள் சேமிக்கப்படும் முதன்மை கோப்புறையைத் தேர்ந்தெடுக்கவும். /Video, /Audio மற்றும் /VeloShare எனத் தானாகப் பிரிக்கப்படும்.',
        tip: 'தனிப்பட்ட வீடியோவுக்கு Extract திரையிலும் வேறு கோப்புறையைத் தேர்வு செய்யலாம்.',
      ),
      TourStepItem(
        targetKey: a.settingsEngineYtDlpKey,
        icon: Icons.system_update_alt_rounded,
        accent: AppTheme.amber,
        targetTab: 4,
        section: 'அமைப்புகள் • Engine',
        title: 'yt-dlp புதுப்பிப்பு & கருவிகள் பழுதுபார்ப்பு',
        description:
            'YouTube, Instagram, Facebook உள்ளிட்ட 1000+ தளங்களை இயக்கும் முக்கிய எஞ்சின் yt-dlp ஆகும். எந்தத் தளமாவது வேலை செய்யாவிட்டால் "Update yt-dlp (Stable)" அல்லது "Nightly" அழுத்தி உடனே புதுப்பிக்கவும்!',
        tip: isDesktop
            ? 'FFmpeg/Deno இல்லையெனில் "Auto-Install / Repair Tools" அழுத்தவும். Close (X) செய்தாலும் System Tray-இல் தொடரும்!'
            : 'செயலியை அப்டேட் செய்யாமலேயே இங்கிருந்து yt-dlp-ஐ புதுப்பித்துக்கொள்ளலாம்.',
      ),
    ];
  }

  @override
  State<VeloSpotlightTour> createState() => _VeloSpotlightTourState();
}

class _VeloSpotlightTourState extends State<VeloSpotlightTour> with TickerProviderStateMixin {
  int _index = 0;
  int _measureToken = 0;
  Rect? _fromRect;
  Rect? _toRect;

  late final AnimationController _morphCtrl;
  late final Animation<double> _morphCurve;
  late final AnimationController _pulseCtrl;
  late final AnimationController _cardFadeCtrl;

  @override
  void initState() {
    super.initState();
    _morphCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _morphCurve = CurvedAnimation(parent: _morphCtrl, curve: Curves.easeInOutCubic);

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _cardFadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => _measureStep(0, animate: false));
  }

  @override
  void dispose() {
    _morphCtrl.dispose();
    _pulseCtrl.dispose();
    _cardFadeCtrl.dispose();
    super.dispose();
  }

  Rect? _findRectForKey(GlobalKey key, Size screen) {
    final ctx = key.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final offset = box.localToGlobal(Offset.zero);
    final raw = (offset & box.size).inflate(6);
    // Clamp highlight cleanly inside visible viewport (avoid overflowing tall cards off-screen)
    final safeTop = math.max(10.0, raw.top);
    final safeBottom = math.min(screen.height - 16.0, raw.bottom);
    final safeLeft = math.max(8.0, raw.left);
    final safeRight = math.min(screen.width - 8.0, raw.right);
    if (safeRight <= safeLeft || safeBottom <= safeTop) return null;
    return Rect.fromLTRB(safeLeft, safeTop, safeRight, safeBottom);
  }

  Future<void> _measureStep(int stepIdx, {bool animate = true}) async {
    if (!mounted || stepIdx < 0 || stepIdx >= widget.steps.length) return;
    final token = ++_measureToken;
    final step = widget.steps[stepIdx];

    // 1. Switch to the step's page tab immediately
    widget.onSwitchTab?.call(step.targetTab);

    // 2. Wait a frame so the IndexedStack tab is active and laid out
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || token != _measureToken) return;

    // 3. Smoothly auto-scroll the target card inside Scrollable pages (e.g., Settings -> Token / yt-dlp)
    final targetCtx = step.targetKey.currentContext;
    if (targetCtx != null && targetCtx.mounted) {
      final scrollable = Scrollable.maybeOf(targetCtx);
      if (scrollable != null) {
        try {
          await Scrollable.ensureVisible(
            targetCtx,
            duration: animate ? const Duration(milliseconds: 360) : Duration.zero,
            curve: Curves.easeOutCubic,
            alignment: 0.24,
          );
        } catch (_) {}
      }
    }

    // 4. Wait one more frame so scroll offset settles before measuring RenderBox coordinates
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || token != _measureToken) return;

    final screen = MediaQuery.of(context).size;
    final measured = _findRectForKey(step.targetKey, screen) ??
        Rect.fromCenter(
          center: Offset(screen.width / 2, screen.height * 0.32),
          width: math.min(screen.width - 44, 340),
          height: 84,
        );

    setState(() {
      _fromRect = animate ? (_toRect ?? measured) : measured;
      _toRect = measured;
      _index = stepIdx;
    });

    if (animate) {
      _morphCtrl.forward(from: 0);
    } else {
      _morphCtrl.value = 1.0;
    }
    _cardFadeCtrl.forward(from: 0);
  }

  void _next() {
    if (_index + 1 >= widget.steps.length) {
      widget.onFinish();
      return;
    }
    _measureStep(_index + 1);
  }

  void _prev() {
    if (_index <= 0) return;
    _measureStep(_index - 1);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    final step = widget.steps[_index];
    final isLast = _index == widget.steps.length - 1;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Material(
      color: Colors.transparent,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_morphCtrl, _pulseCtrl]),
          builder: (context, _) {
            final currentRect = Rect.lerp(
                  _fromRect ?? _toRect ?? Rect.zero,
                  _toRect ?? Rect.zero,
                  _morphCurve.value,
                ) ??
                Rect.zero;

            // Compute smart non-overlapping placement for tooltip card + bouncing arrow
            final cardMaxWidth = math.min(screen.width - 28, 430.0);
            const approxCardH = 268.0;
            final spaceBelow = screen.height - currentRect.bottom;
            final spaceAbove = currentRect.top;
            final bool targetIsLeftSidebar =
                screen.width >= 760 && currentRect.right < 260 && currentRect.width < 240;
            final bool placeBelow = !targetIsLeftSidebar && (spaceBelow >= approxCardH + 34 || spaceBelow >= spaceAbove);

            double cardLeft;
            double cardTop;
            Offset arrowStart;
            Offset arrowTip;
            final bob = (_pulseCtrl.value - 0.5) * 7.5;

            if (targetIsLeftSidebar) {
              cardLeft = (currentRect.right + 42).clamp(14.0, screen.width - cardMaxWidth - 14);
              cardTop = (currentRect.center.dy - approxCardH / 2)
                  .clamp(24.0, math.max(24.0, screen.height - approxCardH - 20));
              arrowStart = Offset(cardLeft - 4 + bob, currentRect.center.dy.clamp(cardTop + 26, cardTop + 190));
              arrowTip = Offset(currentRect.right + 8 + bob * 0.4, currentRect.center.dy);
            } else if (placeBelow) {
              cardLeft = (currentRect.center.dx - cardMaxWidth / 2)
                  .clamp(14.0, screen.width - cardMaxWidth - 14);
              cardTop = (currentRect.bottom + 36)
                  .clamp(20.0, math.max(20.0, screen.height - approxCardH - 18));
              final ax = currentRect.center.dx.clamp(cardLeft + 34, cardLeft + cardMaxWidth - 34);
              arrowStart = Offset(ax, cardTop - 4 + bob);
              arrowTip = Offset(ax, math.min(cardTop - 16, currentRect.bottom + 7 + bob * 0.4));
            } else {
              cardLeft = (currentRect.center.dx - cardMaxWidth / 2)
                  .clamp(14.0, screen.width - cardMaxWidth - 14);
              cardTop = (currentRect.top - approxCardH - 36)
                  .clamp(20.0, math.max(20.0, screen.height - approxCardH - 18));
              final ax = currentRect.center.dx.clamp(cardLeft + 34, cardLeft + cardMaxWidth - 34);
              arrowStart = Offset(ax, cardTop + approxCardH + 2 + bob);
              arrowTip = Offset(ax, math.max(cardTop + approxCardH + 14, currentRect.top - 7 + bob * 0.4));
            }

            final progress = (_index + 1) / widget.steps.length;

            return Stack(
              fit: StackFit.expand,
              children: [
                // 1. Dimmed Spotlight Cutout + Glowing Highlight Box + Animated Neon Arrow
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _next,
                  child: CustomPaint(
                    painter: _SpotlightOverlayPainter(
                      highlightRect: currentRect,
                      accent: step.accent,
                      pulse: _pulseCtrl.value,
                      arrowStart: arrowStart,
                      arrowTip: arrowTip,
                    ),
                  ),
                ),

                // 2. Animated Glassmorphic Walkthrough Tooltip Card
                Positioned(
                  left: cardLeft,
                  top: cardTop,
                  width: cardMaxWidth,
                  child: FadeTransition(
                    opacity: CurvedAnimation(parent: _cardFadeCtrl, curve: Curves.easeOut),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: dark
                              ? [
                                  const Color(0xFF131D3A).withValues(alpha: 0.97),
                                  const Color(0xFF0A1023).withValues(alpha: 0.98),
                                ]
                              : [
                                  const Color(0xFFFFFFFF),
                                  const Color(0xFFF6F9FF),
                                ],
                        ),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: step.accent.withValues(alpha: 0.70), width: 1.4),
                        boxShadow: [
                          BoxShadow(
                            color: step.accent.withValues(alpha: 0.28),
                            blurRadius: 28,
                            offset: const Offset(0, 10),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(alpha: dark ? 0.55 : 0.22),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Section badge + step counter
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                decoration: BoxDecoration(
                                  color: step.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(99),
                                  border: Border.all(color: step.accent.withValues(alpha: 0.42)),
                                ),
                                child: Text(
                                  step.section.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.4,
                                    color: step.accent,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${_index + 1} / ${widget.steps.length}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w900,
                                  color: step.accent,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          // Icon + Title
                          Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: step.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(step.icon, color: step.accent, size: 20),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  step.title,
                                  style: TextStyle(
                                    fontSize: 14.2,
                                    fontWeight: FontWeight.w900,
                                    color: dark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 9),
                          // Description
                          Text(
                            step.description,
                            style: TextStyle(
                              fontSize: 12.3,
                              height: 1.42,
                              color: dark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
                            ),
                          ),
                          const SizedBox(height: 9),
                          // Tip callout
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
                            decoration: BoxDecoration(
                              color: step.accent.withValues(alpha: dark ? 0.11 : 0.08),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(color: step.accent.withValues(alpha: 0.25)),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.tips_and_updates_rounded, size: 14, color: step.accent),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    step.tip,
                                    style: TextStyle(
                                      fontSize: 11.2,
                                      height: 1.35,
                                      fontWeight: FontWeight.w600,
                                      color: dark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          // Smooth progress bar
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 4,
                              backgroundColor: dark
                                  ? Colors.white.withValues(alpha: 0.12)
                                  : Colors.black.withValues(alpha: 0.10),
                              valueColor: AlwaysStoppedAnimation<Color>(step.accent),
                            ),
                          ),
                          const SizedBox(height: 11),
                          // Controls Row (Skip | Back | Next/Done)
                          Row(
                            children: [
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: widget.onFinish,
                                child: Text(
                                  'Skip',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                              const Spacer(),
                              if (_index > 0) ...[
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: _prev,
                                  child: const Text('Back', style: TextStyle(fontSize: 12.5)),
                                ),
                                const SizedBox(width: 8),
                              ],
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: step.accent,
                                  foregroundColor: step.accent == AppTheme.cyan ||
                                          step.accent == AppTheme.emerald ||
                                          step.accent == AppTheme.amber
                                      ? Colors.black
                                      : Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: _next,
                                icon: Icon(
                                  isLast ? Icons.check_rounded : Icons.arrow_forward_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  isLast ? 'Done' : 'Next',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SpotlightOverlayPainter extends CustomPainter {
  final Rect highlightRect;
  final Color accent;
  final double pulse;
  final Offset arrowStart;
  final Offset arrowTip;

  _SpotlightOverlayPainter({
    required this.highlightRect,
    required this.accent,
    required this.pulse,
    required this.arrowStart,
    required this.arrowTip,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Darkened backdrop with a real punched-out rounded hole around the target widget
    final fullPath = Path()..addRect(Offset.zero & size);
    final holeRRect = RRect.fromRectAndRadius(highlightRect, const Radius.circular(18));
    final holePath = Path()..addRRect(holeRRect);
    final combined = Path.combine(PathOperation.difference, fullPath, holePath);

    canvas.drawPath(
      combined,
      Paint()..color = const Color(0xFF030712).withValues(alpha: 0.76),
    );

    if (highlightRect.width <= 0 || highlightRect.height <= 0) return;

    // 2. Pulsing outer halo around the highlighted target box
    final glowInflate = 2.0 + pulse * 5.0;
    final glowRect = RRect.fromRectAndRadius(
      highlightRect.inflate(glowInflate),
      const Radius.circular(21),
    );
    canvas.drawRRect(
      glowRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..color = accent.withValues(alpha: 0.35 + (1 - pulse) * 0.35),
    );

    // Crisp bright inner border around target box
    canvas.drawRRect(
      holeRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = accent,
    );

    // 3. Animated glowing neon arrow pointing from the guide card to the target box
    final dx = arrowTip.dx - arrowStart.dx;
    final dy = arrowTip.dy - arrowStart.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist > 10) {
      final linePaint = Paint()
        ..color = accent
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      canvas.drawLine(arrowStart, arrowTip, linePaint);

      final angle = math.atan2(dy, dx);
      const headLen = 11.5;
      const spread = 0.52;
      final p1 = Offset(
        arrowTip.dx - headLen * math.cos(angle - spread),
        arrowTip.dy - headLen * math.sin(angle - spread),
      );
      final p2 = Offset(
        arrowTip.dx - headLen * math.cos(angle + spread),
        arrowTip.dy - headLen * math.sin(angle + spread),
      );
      final headPath = Path()
        ..moveTo(arrowTip.dx, arrowTip.dy)
        ..lineTo(p1.dx, p1.dy)
        ..moveTo(arrowTip.dx, arrowTip.dy)
        ..lineTo(p2.dx, p2.dy);
      canvas.drawPath(headPath, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightOverlayPainter old) =>
      old.highlightRect != highlightRect ||
      old.accent != accent ||
      old.pulse != pulse ||
      old.arrowStart != arrowStart ||
      old.arrowTip != arrowTip;
}
