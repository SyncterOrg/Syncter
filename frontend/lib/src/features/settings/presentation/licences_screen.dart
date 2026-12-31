import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// The licence texts of every package in the app, by package name: Flutter's
/// own list, and the engine's and fonts' from `tool/licenses.py`.
Future<Map<String, List<String>>> loadLicences() async {
  final found = <String, List<String>>{};
  final bundled = jsonDecode(
    await rootBundle.loadString('assets/licenses.json'),
  );
  for (final entry in (bundled as List).cast<Map<String, dynamic>>()) {
    for (final name in (entry['packages'] as List).cast<String>()) {
      (found[name] ??= []).add(entry['text'] as String);
    }
  }
  await for (final entry in LicenseRegistry.licenses) {
    final text = [for (final part in entry.paragraphs) part.text].join('\n\n');
    for (final name in entry.packages) {
      (found[name] ??= []).add(text);
    }
  }
  final names = found.keys.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return {for (final name in names) name: found[name]!};
}

/// "Open-source licences" in Settings.
class LicencesScreen extends StatefulWidget {
  const LicencesScreen({super.key});

  @override
  State<LicencesScreen> createState() => _LicencesScreenState();
}

class _LicencesScreenState extends State<LicencesScreen> {
  late final _licences = loadLicences();

  @override
  Widget build(BuildContext context) => _LicencePage(
    title: 'Open-source licences',
    subtitle: 'The software that Syncter is made with.',
    child: FutureBuilder(
      future: _licences,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const ToneEmptyState(
            subject: ToneIllustrationSubject.error,
            title: 'Could not read the licences',
            body: 'Go back and open this page again.',
          );
        }
        final licences = snapshot.data;
        if (licences == null) return const Center(child: ToneLoader());
        final names = licences.keys.toList();
        return ListView.builder(
          itemCount: names.length,
          itemBuilder: (context, index) => ToneListRow(
            title: names[index],
            minHeight: 48,
            padding: const EdgeInsets.symmetric(vertical: 6),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => _LicenceTextScreen(
                  name: names[index],
                  texts: licences[names[index]]!,
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _LicenceTextScreen extends StatelessWidget {
  const _LicenceTextScreen({required this.name, required this.texts});

  final String name;
  final List<String> texts;

  @override
  Widget build(BuildContext context) {
    // In pieces: one text of thousands of lines is slow to lay out. The files
    // break lines at 80 characters, which no phone fits.
    final parts = [
      for (final text in texts)
        for (final part in text.split(RegExp(r'\n\s*\n')))
          part.replaceAll(RegExp(r'\s*\n\s*'), ' '),
    ];
    return _LicencePage(
      title: name,
      child: SelectionArea(
        child: ListView.builder(
          itemCount: parts.length,
          itemBuilder: (context, index) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(parts[index], style: context.toneBody),
          ),
        ),
      ),
    );
  }
}

class _LicencePage extends StatelessWidget {
  const _LicencePage({required this.title, required this.child, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => QuietPage(
    maxWidth: 760,
    scrollable: false,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TonePushedHeader(
          title: title,
          subtitle: subtitle,
          onBack: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(height: 20),
        Expanded(child: child),
      ],
    ),
  );
}
