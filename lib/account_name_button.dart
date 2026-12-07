import 'dart:async';

import 'package:flutter/material.dart';

class AccountNameButton extends StatefulWidget {
  const AccountNameButton({super.key, required this.name});

  final String? name;

  @override
  State<AccountNameButton> createState() => _AccountNameButtonState();
}

class _AccountNameButtonState extends State<AccountNameButton> {
  final _link = LayerLink();
  final _overlay = OverlayPortalController();
  Timer? _dismissTimer;

  void _showName() {
    _overlay.show();
    _dismissTimer?.cancel();
    _dismissTimer = Timer(const Duration(seconds: 2), _hideName);
  }

  void _hideName() {
    _dismissTimer?.cancel();
    if (_overlay.isShowing) _overlay.hide();
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.name?.trim() ?? '';
    final anchor = AlignmentDirectional.bottomStart.resolve(
      Directionality.of(context),
    );
    final colors = Theme.of(context).colorScheme;
    return OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: (context) => Positioned.fill(
        child: IgnorePointer(
          child: Align(
            alignment: Alignment.topLeft,
            child: CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: anchor,
              followerAnchor: Alignment(anchor.x, -1),
              offset: const Offset(0, 4),
              child: Material(
                color: colors.inverseSurface,
                elevation: 2,
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: colors.onInverseSurface,
                            ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _link,
        child: TapRegion(
          onTapOutside: (_) => _hideName(),
          child: IconButton(
            onPressed: name.isEmpty ? null : _showName,
            icon: const CircleAvatar(
              radius: 16,
              backgroundColor: Color(0x1FFFFFFF),
              child: Icon(
                Icons.person_outline,
                size: 22,
                color: Colors.white,
                semanticLabel: 'Account',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
