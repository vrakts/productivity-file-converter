import 'package:material_ui/material_ui.dart';

import '../services/converter_service.dart';
import 'history.dart';
import 'jobs.dart';
import 'settings.dart';

/// Makes the app's controllers available to every widget.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.settings,
    required this.history,
    required this.converter,
    required this.jobs,
    required super.child,
  });

  final SettingsController settings;
  final HistoryController history;
  final ConverterService converter;
  final JobsController jobs;

  static AppScope of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope found in context');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}
