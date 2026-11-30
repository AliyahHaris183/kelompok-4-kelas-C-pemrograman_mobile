import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:catlendar/core/utils/date_utils.dart';
import 'package:catlendar/features/care/data/models/schedule.dart';
import 'package:catlendar/features/care/presentation/providers/care_providers.dart';
import 'package:catlendar/features/care/presentation/utils/care_labels.dart';
import 'package:catlendar/features/cats/data/models/cat.dart';
import 'package:catlendar/features/cats/presentation/providers/cat_providers.dart';

class PastSchedulePromptListener extends ConsumerStatefulWidget {
  const PastSchedulePromptListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PastSchedulePromptListener> createState() =>
      _PastSchedulePromptListenerState();
}

class _PastSchedulePromptListenerState
    extends ConsumerState<PastSchedulePromptListener> {
  final Set<String> _promptedIds = <String>{};
  bool _dialogOpen = false;

  void _checkOverdue(List<Schedule> schedules, List<Cat> cats) {
    if (_dialogOpen || !mounted) return;
    final today = AppDateUtils.dateOnly(DateTime.now());
    final missedIds = ref.read(missedScheduleIdsProvider);

    final overdue = schedules.where((s) {
      if (!s.isActive) return false;
      if (_promptedIds.contains(s.scheduleId)) return false;
      if (missedIds.contains(s.scheduleId)) return false;
      return AppDateUtils.isBeforeDay(s.nextDate, today);
    }).toList()
      ..sort((a, b) => a.nextDate.compareTo(b.nextDate));

    if (overdue.isEmpty) return;

    final target = overdue.first;
    final catName = cats
            .where((c) => c.catId == target.catId)
            .map((c) => c.name)
            .firstOrNull ??
        'your cat';

    _promptedIds.add(target.scheduleId);
    _dialogOpen = true;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final careName =
          careTypeLabel(target.careType, customName: target.customName);
      final dateStr = AppDateUtils.formatDate(target.nextDate);

      final result = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.event_busy_rounded, color: Color(0xFFD32F2F)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Missed Care Schedule',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ),
            ],
          ),
          content: Text(
            'The $careName schedule for $catName on $dateStr is past due. '
            'Was this care completed?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('missed'),
              child: const Text(
                'Not Yet (Record Missed)',
                style: TextStyle(color: Color(0xFFB71C1C)),
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('done'),
              child: const Text('Completed'),
            ),
          ],
        ),
      );

      _dialogOpen = false;
      if (!mounted) return;

      final controller = ref.read(careActionControllerProvider.notifier);
      if (result == 'done') {
        await controller.resolvePastSchedule(
          schedule: target,
          completed: true,
        );
      } else if (result == 'missed') {
        await controller.resolvePastSchedule(
          schedule: target,
          completed: false,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              duration: Duration(seconds: 3),
              content: Text(
                'Recorded as missed. You can reschedule it anytime in the Calendar.',
              ),
            ),
          );
      }

      final latestSchedules =
          ref.read(schedulesByOwnerProvider).value ?? const <Schedule>[];
      final latestCats = ref.read(userCatsProvider).value ?? const <Cat>[];
      _checkOverdue(latestSchedules, latestCats);
    });
  }

  @override
  Widget build(BuildContext context) {
    final schedulesAsync = ref.watch(schedulesByOwnerProvider);
    final catsAsync = ref.watch(userCatsProvider);

    final schedules = schedulesAsync.value;
    final cats = catsAsync.value;
    if (schedules != null && cats != null) {
      _checkOverdue(schedules, cats);
    }

    return widget.child;
  }
}
