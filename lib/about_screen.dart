import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'dashboard_widgets.dart';

const _pagePadding = EdgeInsets.fromLTRB(
  12,
  CurvedGradientAppBar.contentTopSpacing,
  12,
  20,
);

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _AboutPage(
      title: 'About Spend Tracker',
      child: ListView(
        padding: _pagePadding,
        children: [
          DashboardPanel(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.asset(
                    'assets/logo.png',
                    width: 60,
                    height: 60,
                    fit: BoxFit.contain,
                    excludeFromSemantics: true,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Spend Tracker',
                  style: theme.textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  'Track daily spending, income, and upcoming bills.',
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  'Add transactions by hand, paste copied bank SMS, or import a bank statement PDF. '
                  'Use Accounts to track separate balances and transfers.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          DashboardPanel(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Open-source licenses'),
              subtitle:
                  const Text('Notices for libraries and fonts used in the app'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => const _LicensesScreen(),
              )),
            ),
          ),
        ],
      ),
    );
  }
}

class _AboutPage extends StatelessWidget {
  const _AboutPage({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: CurvedGradientAppBar(
          title: title,
          automaticallyImplyLeading: true,
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: child,
            ),
          ),
        ),
      );
}

class _LicensesScreen extends StatefulWidget {
  const _LicensesScreen();

  @override
  State<_LicensesScreen> createState() => _LicensesScreenState();
}

class _LicensesScreenState extends State<_LicensesScreen> {
  late var _licenses = _loadLicenses();

  Future<List<MapEntry<String, List<LicenseEntry>>>> _loadLicenses() async {
    final packages = <String, List<LicenseEntry>>{};
    await for (final license in LicenseRegistry.licenses) {
      for (final name in license.packages.toSet()) {
        (packages[name] ??= []).add(license);
      }
    }
    final inter = await rootBundle.loadString('assets/fonts/inter/OFL.txt');
    (packages['Inter'] ??= [])
        .add(LicenseEntryWithLineBreaks(['Inter'], inter));
    return packages.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
  }

  @override
  Widget build(BuildContext context) => _AboutPage(
        title: 'Open-source licenses',
        child: FutureBuilder(
          future: _licenses,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: TextButton.icon(
                  onPressed: () {
                    final licenses = _loadLicenses();
                    setState(() {
                      _licenses = licenses;
                    });
                  },
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Retry loading licenses'),
                ),
              );
            }
            final packages = snapshot.data;
            if (packages == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return ListView.separated(
              padding: _pagePadding,
              itemCount: packages.length,
              separatorBuilder: (_, index) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final package = packages[index];
                final count = package.value.length;
                return DashboardPanel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    title: Text(package.key),
                    subtitle:
                        Text(count == 1 ? '1 license' : '$count licenses'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () =>
                        Navigator.of(context).push<void>(MaterialPageRoute(
                      builder: (_) => _LicenseDetails(
                        packageName: package.key,
                        entries: package.value,
                      ),
                    )),
                  ),
                );
              },
            );
          },
        ),
      );
}

class _LicenseDetails extends StatelessWidget {
  const _LicenseDetails({required this.packageName, required this.entries});

  final String packageName;
  final List<LicenseEntry> entries;

  @override
  Widget build(BuildContext context) => _AboutPage(
        title: packageName,
        child: SelectionArea(
          child: ListView.separated(
            padding: _pagePadding,
            itemCount: entries.length,
            separatorBuilder: (_, index) => const SizedBox(height: 12),
            itemBuilder: (context, index) => DashboardPanel(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final paragraph in entries[index].paragraphs)
                    Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: paragraph.indent.clamp(0, 3) * 12.0,
                        bottom: 12,
                      ),
                      child: Text(
                        paragraph.text,
                        textAlign:
                            paragraph.indent == LicenseParagraph.centeredIndent
                                ? TextAlign.center
                                : TextAlign.start,
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(height: 1.5),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}
