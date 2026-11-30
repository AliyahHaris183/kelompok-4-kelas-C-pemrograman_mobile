import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:catlendar/app/router/app_routes.dart';
import 'package:catlendar/core/utils/date_utils.dart';
import 'package:catlendar/core/widgets/cat_avatar.dart';
import 'package:catlendar/features/care/data/models/care_type.dart';
import 'package:catlendar/features/care/data/models/holiday.dart';
import 'package:catlendar/features/care/data/models/reminder_option.dart';
import 'package:catlendar/features/care/domain/care_inputs.dart';
import 'package:catlendar/features/care/presentation/providers/care_providers.dart';
import 'package:catlendar/features/care/presentation/utils/care_labels.dart';
import 'package:catlendar/features/care/presentation/theme/care_theme.dart';
import 'package:catlendar/features/care/presentation/widgets/care_date_field.dart';
import 'package:catlendar/features/cats/presentation/providers/cat_providers.dart';

/// Layar 18: Let's schedule your cat's next grooming session!
class ScheduleSetupScreen extends ConsumerStatefulWidget {
  const ScheduleSetupScreen({super.key, required this.catId});

  final String catId;

  @override
  ConsumerState<ScheduleSetupScreen> createState() => _ScheduleSetupScreenState();
}

class _ScheduleSetupScreenState extends ConsumerState<ScheduleSetupScreen> {
  static const List<CareType> _standardTypes = [
    CareType.bath,
    CareType.flea,
    CareType.fungal,
    CareType.vetVisit,
    CareType.vaccination,
  ];

  static const Map<CareType, String> _labels = {
    CareType.bath: 'Next bath',
    CareType.flea: 'Next flea treatment',
    CareType.fungal: 'Next fungal treatment',
    CareType.vetVisit: 'Next vet visit',
    CareType.vaccination: 'Next vaccination',
  };

  final Map<CareType, DateTime?> _dates = {
    for (final type in _standardTypes) type: null,
  };
  final TextEditingController _customName = TextEditingController();
  DateTime? _customDate;
  final Set<ReminderOption> _selectedReminders = {ReminderOption.aWeek};
  bool _saving = false;

  @override
  void dispose() {
    _customName.dispose();
    super.dispose();
  }

  int _requiredDays(ReminderOption option) {
    switch (option) {
      case ReminderOption.aWeek:
        return 7;
      case ReminderOption.threeDays:
        return 3;
      case ReminderOption.oneDay:
        return 1;
      case ReminderOption.dDay:
      case ReminderOption.none:
        return 0;
    }
  }

  int? _minSelectedDaysAhead() {
    final today = AppDateUtils.dateOnly(DateTime.now());
    final selected = <DateTime>[
      for (final d in _dates.values)
        if (d != null) AppDateUtils.dateOnly(d),
      if (_customDate != null) AppDateUtils.dateOnly(_customDate!),
    ];
    if (selected.isEmpty) return null;
    selected.sort();
    return selected.first.difference(today).inDays;
  }

  bool _isReminderAllowed(ReminderOption option) {
    final minDays = _minSelectedDaysAhead();
    if (minDays == null) return true;
    return minDays >= _requiredDays(option);
  }

  void _syncRemindersWithDates() {
    if (_selectedReminders.contains(ReminderOption.none)) {
      _selectedReminders
        ..clear()
        ..add(ReminderOption.none);
      return;
    }
    _selectedReminders.removeWhere((opt) => !_isReminderAllowed(opt));
    if (_selectedReminders.isEmpty) {
      const priority = [
        ReminderOption.aWeek,
        ReminderOption.threeDays,
        ReminderOption.oneDay,
        ReminderOption.dDay,
        ReminderOption.none,
      ];
      for (final opt in priority) {
        if (_isReminderAllowed(opt)) {
          _selectedReminders.add(opt);
          break;
        }
      }
    }
  }

  void _toggleReminder(ReminderOption option, bool? checked) {
    final isChecked = checked ?? false;
    setState(() {
      if (option == ReminderOption.none) {
        if (isChecked) {
          _selectedReminders
            ..clear()
            ..add(ReminderOption.none);
        } else {
          _selectedReminders.remove(ReminderOption.none);
          _syncRemindersWithDates();
        }
        return;
      }

      if (!_isReminderAllowed(option)) return;
      _selectedReminders.remove(ReminderOption.none);
      if (isChecked) {
        _selectedReminders.add(option);
      } else {
        _selectedReminders.remove(option);
        if (_selectedReminders.isEmpty) {
          _selectedReminders.add(ReminderOption.none);
        }
      }
    });
  }

  DateTime _firstAllowed() =>
      AppDateUtils.dateOnly(DateTime.now()).add(const Duration(days: 1));

  DateTime _lastAllowed() => DateTime(DateTime.now().year + 3, 12, 31);

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _handleBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.home.path);
    }
  }

  Future<void> _save(String catName) async {
    final name = _customName.text.trim();
    if (_customDate != null && name.isEmpty) {
      _snack('Custom event name is required.');
      return;
    }

    final inputs = <ScheduleInput>[
      for (final type in _standardTypes)
        if (_dates[type] != null)
          ScheduleInput(careType: type, nextDate: _dates[type]!),
      if (_customDate != null)
        ScheduleInput(
          careType: CareType.custom,
          customName: name,
          nextDate: _customDate!,
        ),
    ];

    final reminderList = _selectedReminders.contains(ReminderOption.none)
        ? const [ReminderOption.none]
        : _selectedReminders.toList();

    setState(() => _saving = true);
    late final ScheduleSaveResult result;
    try {
      result = await ref.read(careActionControllerProvider.notifier).saveSchedules(catId: widget.catId, catName: catName, inputs: inputs, reminders: reminderList);
    } finally {
      if (mounted) setState(() => _saving = false);
    }

    switch (result) {
      case ScheduleSaved(:final savedCount, :final remindersScheduled, :final reminderDenied):
        final hasReminder = !reminderList.contains(ReminderOption.none);
        final notes = <String>[
          '$savedCount schedule(s) saved.',
          if (reminderDenied)
            'Notification permission denied; reminders were not scheduled.'
          else if (hasReminder)
            '$remindersScheduled reminder(s) scheduled.',
        ];
        _snack(notes.join(' '));
        _handleBack();
      case ScheduleInvalid(:final messages):
        _snack(messages.join('\n'));
      case ScheduleFailed(:final message):
        _snack(message);
    }
  }

  Widget _holidayNotice(DateTime? date) {
    if (date == null) return const SizedBox.shrink();
    final holidays = ref.watch(holidaysProvider(date.year));
    final list = holidays.value ?? const <Holiday>[];
    Holiday? match;
    for (final holiday in list) {
      if (AppDateUtils.isSameDay(holiday.date, date)) {
        match = holiday;
        break;
      }
    }
    if (match == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 16),
      child: Text(
        'This date is a holiday: ${match.name}. The schedule can still be saved.',
        style: TextStyle(
          color: Theme.of(context).colorScheme.error,
          fontSize: 12,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(data: CareTheme.of(context), child: _body(context));
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final cat = ref.watch(catByIdProvider(widget.catId)).value;
    final catName = cat?.name ?? 'your cat';
    final isNoneSelected = _selectedReminders.contains(ReminderOption.none);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: _handleBack,
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          children: [
            Text(
              "Let's schedule your cat's next grooming session!",
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                fontSize: 24,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 16),
            Center(
              child: CatAvatar(
                avatarId: cat?.avatarId,
                catColor: cat?.color,
                radius: 50,
                fallbackName: cat?.name,
              ),
            ),
            Center(
              child: TextButton(
                onPressed: () => context.push(
                  AppRoutes.editCat.location(pathParameters: {AppRoutes.catIdParam: widget.catId}),
                ),
                child: const Text(
                  'Edit profile picture',
                  style: TextStyle(color: CareTheme.ink, decoration: TextDecoration.underline),
                ),
              ),
            ),
            const SizedBox(height: 24),
            for (final type in _standardTypes) ...[
              CareDateField(
                label: _labels[type]!,
                icon: careTypeIcon(type),
                value: _dates[type],
                onPick: () async {
                  final picked = await pickCareDate(
                    context,
                    initial: _dates[type],
                    firstDate: _firstAllowed(),
                    lastDate: _lastAllowed(),
                  );
                  if (picked != null) {
                    setState(() {
                      _dates[type] = picked;
                      _syncRemindersWithDates();
                    });
                  }
                },
                onClear: () => setState(() {
                  _dates[type] = null;
                  _syncRemindersWithDates();
                }),
              ),
              _holidayNotice(_dates[type]),
              const SizedBox(height: 12),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: const Color(0xFFD0D0D0)),
              ),
              child: Row(
                children: [
                  Icon(careTypeIcon(CareType.custom), size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _customName,
                      decoration: const InputDecoration(
                        hintText: 'Next custom event (activity name)',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final picked = await pickCareDate(
                        context,
                        initial: _customDate,
                        firstDate: _firstAllowed(),
                        lastDate: _lastAllowed(),
                      );
                      if (picked != null) {
                        setState(() {
                          _customDate = picked;
                          _syncRemindersWithDates();
                        });
                      }
                    },
                    child: Text(
                      _customDate == null
                          ? 'Pick date'
                          : AppDateUtils.formatDate(_customDate!),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (_customDate != null)
                    IconButton(
                      tooltip: 'Clear date',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() {
                        _customDate = null;
                        _syncRemindersWithDates();
                      }),
                    ),
                ],
              ),
            ),
            _holidayNotice(_customDate),
            const SizedBox(height: 24),
            Text(
              'Remind me?',
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Column(
              children: [
                for (final option in ReminderOption.values)
                  Builder(
                    builder: (context) {
                      final isNone = option == ReminderOption.none;
                      final allowed = _isReminderAllowed(option);
                      final enabled = isNone ? true : (!isNoneSelected && allowed);
                      final checked = _selectedReminders.contains(option);
                      return CheckboxListTile(
                        value: checked,
                        onChanged: enabled ? (val) => _toggleReminder(option, val) : null,
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          reminderLabel(option.value),
                          style: TextStyle(
                            color: enabled ? CareTheme.ink : Colors.grey.shade400,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : () => _save(catName),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: _saving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
