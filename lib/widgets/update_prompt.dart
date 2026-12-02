import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/app_theme.dart';
import '../design/spot.dart';
import '../navigation.dart';
import '../providers.dart';
import '../services/app_update.dart';
import 'crocuta_mark.dart';
import 'glass_surfaces.dart';
import 'toast.dart';

/// This Crocuta's version, like `1.4.0 (6)`, or null where it is not
/// known (in tests there is no native side).
Future<String?> appVersionLabel() async {
  try {
    final info = await PackageInfo.fromPlatform();
    return info.buildNumber.isEmpty
        ? info.version
        : '${info.version} (${info.buildNumber})';
  } catch (_) {
    return null;
  }
}

/// Checks whether there is a newer Crocuta and, if there is, says so.
///
/// At launch ([manual] false) at most once a day, and never again
/// for a version already answered with "Not Now". From the
/// settings ([manual] true) always, and it also says when there is
/// nothing.
Future<void> checkForUpdates(WidgetRef ref, {bool manual = false}) async {
  final storage = ref.read(storageServiceProvider);
  final service = ref.read(appUpdateServiceProvider);
  if (!manual) {
    final last = storage.lastUpdateCheck;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(hours: 20)) {
      return;
    }
  }
  final current = (await PackageInfo.fromPlatform()).version;
  final release = await service.latest();
  if (release == null) {
    if (manual) {
      showToast("Couldn't Check for Updates", icon: Icons.cloud_off_rounded);
    }
    return;
  }
  await storage.setLastUpdateCheck(DateTime.now());
  if (!isNewerVersion(release.version, current)) {
    // The installed one is the latest: the APK downloaded to get there is
    // no longer needed.
    unawaited(service.cleanUp());
    if (manual) {
      showToast("You're Up to Date", icon: Icons.check_circle_rounded);
    }
    return;
  }
  if (!manual && storage.skippedUpdate == release.version) return;
  await offerUpdate(ref, release);
}

/// Offers [release]: the news in brief, and "Update" or "Not Now".
Future<void> offerUpdate(WidgetRef ref, AppRelease release) async {
  final storage = ref.read(storageServiceProvider);
  final service = ref.read(appUpdateServiceProvider);
  final context = rootNavigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  final android = Platform.isAndroid && release.androidApk != null;
  final ok = await showGlassAlert<bool>(
    context: context,
    icon: const CrocutaMark(size: 52),
    title: 'Crocuta ${release.version}',
    content: _WhatsNew(release: release, android: android),
    actions: [
      const GlassAlertAction(label: 'Not Now', value: false),
      GlassAlertAction(
        label: android ? 'Update' : 'Get It',
        value: true,
        isDefault: true,
      ),
    ],
  );
  // Closed by tapping outside: it will ask again. "Not Now": not for this one.
  if (ok == false) await storage.setSkippedUpdate(release.version);
  if (ok != true) return;
  if (!android) {
    await launchUrl(
      Uri.parse(release.pageUrl),
      mode: LaunchMode.externalApplication,
    );
    return;
  }
  showToast(
    'Downloading Crocuta ${release.version}…',
    icon: Icons.download_rounded,
  );
  try {
    final outcome = await service.installAndroid(release);
    if (outcome == 'permission') {
      showToast(
        'Allow Crocuta to install updates, then tap Update again',
        icon: Icons.security_rounded,
      );
    }
  } catch (e) {
    debugPrint('updates: APK not installed ($e)');
    showToast(
      'Update Failed',
      icon: Icons.error_outline_rounded,
      actionLabel: 'Open Page',
      onAction: () => unawaited(
        launchUrl(
          Uri.parse(release.pageUrl),
          mode: LaunchMode.externalApplication,
        ),
      ),
    );
  }
}

/// A release's news in the notice: the titles of the notes, each with
/// its little blob in the track's colour, and below how to update.
class _WhatsNew extends StatelessWidget {
  final AppRelease release;
  final bool android;

  const _WhatsNew({required this.release, required this.android});

  @override
  Widget build(BuildContext context) {
    final highlights = release.highlights();
    final muted = context.texts.bodySmall?.copyWith(
      color: context.colors.textMuted,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "What's new",
          textAlign: TextAlign.center,
          style: context.texts.bodyMedium?.copyWith(
            color: context.colors.textMuted,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (highlights.isEmpty)
          Text(release.summary, style: context.texts.bodyMedium)
        else
          for (final (i, h) in highlights.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Spot(
                      seed: 'update-$i',
                      child: Container(
                        width: 12,
                        height: 12,
                        color: context.colors.accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      h,
                      style: context.texts.bodyMedium?.copyWith(
                        color: context.colors.textStrong,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        const SizedBox(height: AppSpacing.md),
        Text(
          android
              ? 'Downloads here, then Android asks you to install it.'
              : 'Opens the release page to download it.',
          textAlign: TextAlign.center,
          style: muted,
        ),
      ],
    );
  }
}
