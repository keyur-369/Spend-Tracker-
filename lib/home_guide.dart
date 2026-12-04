import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum HomeGuideTarget {
  statement,
  sms,
  manual,
  month,
  payments,
  account,
  appLock,
  autoLock,
  changePin,
  screenshots,
  widgetAmounts,
  cloudSync,
  monthReport,
  replay,
}

enum HomeGuideOutcome { completed, skipped }

class HomeGuideProgress {
  static String _key(String owner) => 'home_guide_v1_seen:$owner';

  static Future<bool> hasSeen(String owner) async =>
      (await SharedPreferences.getInstance()).getBool(_key(owner)) ?? false;

  static Future<void> markSeen(String owner) async {
    await (await SharedPreferences.getInstance()).setBool(_key(owner), true);
  }
}

Future<HomeGuideOutcome?> showHomeGuide(
  BuildContext context, {
  String? name,
  Map<HomeGuideTarget, GlobalKey> anchors = const {},
}) =>
    _showGuide(
      context,
      steps: _dashboardSteps(name),
      anchors: anchors,
      finalLabel: 'Open Account',
      welcome: true,
    );

Future<HomeGuideOutcome?> showSettingsGuide(
  BuildContext context, {
  required Map<HomeGuideTarget, GlobalKey> anchors,
}) =>
    _showGuide(
      context,
      steps: _settingsSteps,
      anchors: anchors,
      finalLabel: 'Done',
      scrollToTargets: true,
    );

Future<HomeGuideOutcome?> _showGuide(
  BuildContext context, {
  required List<_GuideStep> steps,
  required Map<HomeGuideTarget, GlobalKey> anchors,
  required String finalLabel,
  bool welcome = false,
  bool scrollToTargets = false,
}) =>
    showGeneralDialog<HomeGuideOutcome>(
      context: context,
      barrierColor: Colors.transparent,
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      pageBuilder: (_, __, ___) => _HomeGuide(
        steps: steps,
        anchors: anchors,
        finalLabel: finalLabel,
        welcome: welcome,
        scrollToTargets: scrollToTargets,
      ),
    );

typedef _GuideStep = ({
  String title,
  String description,
  IconData icon,
  HomeGuideTarget? target,
});

List<_GuideStep> _dashboardSteps(String? name) => [
      (
        title: name == null ? 'Welcome to Spend Tracker' : 'Welcome, $name',
        description:
            'Take a quick tour of the dashboard. You can skip it and replay it later from Settings.',
        icon: Icons.waving_hand_outlined,
        target: null,
      ),
      (
        title: 'Import a bank statement',
        description:
            'Tap the PDF icon and choose your bank statement. Spend Tracker adds supported transactions and skips duplicates. Enter the PDF password if prompted.',
        icon: Icons.picture_as_pdf_outlined,
        target: HomeGuideTarget.statement,
      ),
      (
        title: 'Paste a bank SMS',
        description:
            'Copy a transaction message from your bank, then tap the clipboard icon and paste it to add the transaction.',
        icon: Icons.content_paste_outlined,
        target: HomeGuideTarget.sms,
      ),
      (
        title: 'Add an entry manually',
        description:
            'Tap + Add. Choose Spent or Received, enter the amount and a remark, then select Cash or Online.',
        icon: Icons.add_circle_outline,
        target: HomeGuideTarget.manual,
      ),
      (
        title: 'Review your month',
        description:
            'Use the arrows to switch months. The floating filters show All, Spent, Received, or Untagged entries when available. Tap the report icon for a monthly PDF.',
        icon: Icons.calendar_month_outlined,
        target: HomeGuideTarget.month,
      ),
      (
        title: 'Plan future payments',
        description:
            'Open Future Payments on the current month’s dashboard to add a bill, check next month’s total, and enable due-date reminders.',
        icon: Icons.event_note_outlined,
        target: HomeGuideTarget.payments,
      ),
      (
        title: 'Manage your account',
        description:
            'Open Account to see what each option does. Then we’ll take a closer look at Settings.',
        icon: Icons.person_outline,
        target: HomeGuideTarget.account,
      ),
    ];

const List<_GuideStep> _settingsSteps = [
  (
    title: 'App lock',
    description:
        'Require biometrics, your device lock, or your app PIN to open Spend Tracker.',
    icon: Icons.lock_outline_rounded,
    target: HomeGuideTarget.appLock,
  ),
  (
    title: 'Auto-lock after',
    description:
        'With App Lock on, choose how soon the app locks after you leave it.',
    icon: Icons.timer_outlined,
    target: HomeGuideTarget.autoLock,
  ),
  (
    title: 'Change PIN',
    description: 'Set a new four-digit fallback PIN while App Lock is on.',
    icon: Icons.pin_outlined,
    target: HomeGuideTarget.changePin,
  ),
  (
    title: 'Allow screenshots',
    description:
        'With App Lock on, turn this off to block screenshots and hide the app preview in recent apps.',
    icon: Icons.screenshot_outlined,
    target: HomeGuideTarget.screenshots,
  ),
  (
    title: 'Hide amounts on widgets',
    description: 'Mask the amounts on your Android home-screen widgets.',
    icon: Icons.widgets_outlined,
    target: HomeGuideTarget.widgetAmounts,
  ),
  (
    title: 'Cloud sync',
    description:
        'See when your account last synced, or tap to start a manual sync.',
    icon: Icons.sync_rounded,
    target: HomeGuideTarget.cloudSync,
  ),
  (
    title: 'Month report',
    description:
        'Open the selected month’s PDF to review, share, save, or print it.',
    icon: Icons.summarize_outlined,
    target: HomeGuideTarget.monthReport,
  ),
  (
    title: 'Replay the tour',
    description:
        'Tap How to use Spend Tracker whenever you want to revisit these steps.',
    icon: Icons.help_outline_rounded,
    target: HomeGuideTarget.replay,
  ),
];

class _HomeGuide extends StatefulWidget {
  const _HomeGuide({
    required this.steps,
    required this.anchors,
    required this.finalLabel,
    required this.welcome,
    required this.scrollToTargets,
  });

  final List<_GuideStep> steps;
  final Map<HomeGuideTarget, GlobalKey> anchors;
  final String finalLabel;
  final bool welcome;
  final bool scrollToTargets;

  @override
  State<_HomeGuide> createState() => _HomeGuideState();
}

class _HomeGuideState extends State<_HomeGuide> {
  int _index = 0;
  Rect? _spotlight;

  void _measure(HomeGuideTarget? target, Size size) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anchor = widget.anchors[target]?.currentContext?.findRenderObject();
      final overlay = context.findRenderObject();
      Rect? spotlight;
      if (anchor is RenderBox &&
          anchor.attached &&
          anchor.hasSize &&
          overlay is RenderBox &&
          overlay.hasSize) {
        final origin = overlay.globalToLocal(anchor.localToGlobal(Offset.zero));
        final rect = (origin & anchor.size).inflate(4);
        final viewport = Offset.zero & size;
        if (viewport.contains(rect.center)) {
          spotlight = rect.intersect(viewport);
        }
      }
      if (_spotlight != spotlight) setState(() => _spotlight = spotlight);
    });
  }

  void _moveTo(int index) {
    if (widget.scrollToTargets) {
      final target = widget.steps[index].target;
      final targetContext = widget.anchors[target]?.currentContext;
      if (targetContext != null) {
        Scrollable.ensureVisible(targetContext, alignment: 0.22);
      }
    }
    setState(() {
      _index = index;
      _spotlight = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final steps = widget.steps;
    final step = steps[_index];
    final last = _index == steps.length - 1;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        _measure(step.target, size);
        final spotlight = _spotlight;
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final alignment = spotlight == null
            ? Alignment.center
            : spotlight.center.dy > size.height / 2
                ? Alignment.topCenter
                : Alignment.bottomCenter;

        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: CustomPaint(
                painter: _GuideScrim(spotlight, scheme.primaryContainer),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: alignment,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: Material(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(24),
                      clipBehavior: Clip.antiAlias,
                      elevation: 10,
                      shadowColor: Colors.black.withValues(alpha: 0.32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TourBanner(
                            title: step.title,
                            icon: step.icon,
                            position: _index + 1,
                            stepCount: steps.length,
                            onSkip: () => Navigator.pop(
                              context,
                              HomeGuideOutcome.skipped,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(step.description,
                                    style: theme.textTheme.bodyMedium),
                                const SizedBox(height: 16),
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (_index > 0)
                                        TextButton.icon(
                                          onPressed: () => _moveTo(_index - 1),
                                          icon: const Icon(
                                              Icons.chevron_left_rounded),
                                          label: const Text('Back'),
                                        ),
                                      FilledButton(
                                        onPressed: last
                                            ? () => Navigator.pop(
                                                  context,
                                                  HomeGuideOutcome.completed,
                                                )
                                            : () => _moveTo(_index + 1),
                                        child: Text(
                                          last
                                              ? widget.finalLabel
                                              : _index == 0 && widget.welcome
                                                  ? 'Start tour'
                                                  : 'Next',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class TourBanner extends StatelessWidget {
  const TourBanner({
    super.key,
    required this.title,
    required this.icon,
    required this.onSkip,
    this.position,
    this.stepCount,
  });

  final String title;
  final IconData icon;
  final VoidCallback onSkip;
  final int? position;
  final int? stepCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final current = position;
    final total = stepCount;
    final stepLabel =
        current != null && total != null ? '$current of $total' : null;

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primary, scheme.tertiary],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: stepLabel == null
                  ? WrapAlignment.end
                  : WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                if (stepLabel != null)
                  Text(
                    stepLabel,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                TextButton(
                  onPressed: onSkip,
                  style:
                      TextButton.styleFrom(foregroundColor: scheme.onPrimary),
                  child: const Text('Skip tour'),
                ),
              ],
            ),
            if (current != null && total != null) ...[
              ExcludeSemantics(
                child: Row(
                  children: [
                    for (var i = 0; i < total; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Expanded(
                        child: Container(
                          height: 4,
                          decoration: BoxDecoration(
                            color: scheme.onPrimary
                                .withValues(alpha: i < current ? 1 : 0.28),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.onPrimary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Icon(icon, size: 21, color: scheme.onPrimary),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    header: true,
                    liveRegion: true,
                    child: Text(
                      title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: scheme.onPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GuideScrim extends CustomPainter {
  const _GuideScrim(this.spotlight, this.outline);

  final Rect? spotlight;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    final target = spotlight;
    if (target != null) {
      final hole = RRect.fromRectAndRadius(target, const Radius.circular(14));
      path.addRRect(hole);
      canvas.drawPath(path, Paint()..color = const Color(0x99000000));
      canvas.drawRRect(
        hole.inflate(3),
        Paint()
          ..color = outline.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      canvas.drawRRect(
        hole,
        Paint()
          ..color = outline
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      return;
    }
    canvas.drawPath(path, Paint()..color = const Color(0x99000000));
  }

  @override
  bool shouldRepaint(_GuideScrim oldDelegate) =>
      oldDelegate.spotlight != spotlight || oldDelegate.outline != outline;
}
