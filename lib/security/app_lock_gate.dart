import 'package:flutter/material.dart';

import 'app_lock.dart';
import 'lock_screen.dart';

/// Wraps the whole app: locks it when it goes to the background (after the chosen delay) and on a cold start.
class AppLockGate extends StatefulWidget {
  final Widget child;
  const AppLockGate({super.key, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) AppLock.I.onPaused();
    if (state == AppLifecycleState.resumed) AppLock.I.onResumed();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppLock.I,
      builder: (context, _) => Stack(children: [
        widget.child,
        if (AppLock.I.locked) const Positioned.fill(child: LockScreen()),
      ]),
    );
  }
}
