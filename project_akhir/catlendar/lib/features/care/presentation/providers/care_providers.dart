import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:catlendar/core/errors/app_exception.dart';
import 'package:catlendar/core/notifications/local_notification_service.dart';
import 'package:catlendar/core/providers/firebase_providers.dart';
import 'package:catlendar/core/providers/http_provider.dart';
import 'package:catlendar/core/providers/notification_providers.dart';
import 'package:catlendar/core/providers/session_providers.dart';
import 'package:catlendar/core/utils/date_utils.dart';
import 'package:catlendar/core/utils/validators.dart';
import 'package:catlendar/features/care/data/datasources/care_record_firestore_data_source.dart';
import 'package:catlendar/features/care/data/datasources/holiday_api_data_source.dart';
import 'package:catlendar/features/care/data/datasources/schedule_firestore_data_source.dart';
import 'package:catlendar/features/care/data/models/care_record.dart';
import 'package:catlendar/features/care/data/models/holiday.dart';
import 'package:catlendar/features/care/data/models/reminder_option.dart';
import 'package:catlendar/features/care/data/models/schedule.dart';
import 'package:catlendar/features/care/data/repositories/care_record_repository_impl.dart';
import 'package:catlendar/features/care/data/repositories/schedule_repository_impl.dart';
import 'package:catlendar/features/care/domain/care_inputs.dart';
import 'package:catlendar/features/care/domain/reminder_planner.dart';
import 'package:catlendar/features/care/domain/repositories/care_record_repository.dart';
import 'package:catlendar/features/care/domain/repositories/schedule_repository.dart';
import 'package:catlendar/features/care/data/models/care_type.dart';
import 'package:catlendar/features/care/presentation/utils/care_labels.dart';

final careRecordRepositoryProvider = Provider<CareRecordRepository>(
  (ref) => CareRecordRepositoryImpl(
    CareRecordFirestoreDataSource(ref.watch(firebaseFirestoreProvider)),
  ),
);

final scheduleRepositoryProvider = Provider<ScheduleRepository>(
  (ref) => ScheduleRepositoryImpl(
    ScheduleFirestoreDataSource(ref.watch(firebaseFirestoreProvider)),
  ),
);

final holidayDataSourceProvider = Provider<HolidayApiDataSource>(
  (ref) => HolidayApiDataSource(ref.watch(httpClientProvider)),
);

final holidaysProvider = FutureProvider.family<List<Holiday>, int>(
  (ref, year) => ref.watch(holidayDataSourceProvider).fetchHolidays(year: year),
);

final careRecordsByCatProvider =
    StreamProvider.family<List<CareRecord>, String>((ref, catId) {
  final ownerId = ref.watch(currentUserIdProvider);
  if (ownerId == null) return Stream.value(const <CareRecord>[]);
  return ref
      .watch(careRecordRepositoryProvider)
      .watchRecordsByCat(ownerId: ownerId, catId: catId);
});

final careRecordsByOwnerProvider = StreamProvider<List<CareRecord>>((ref) {
  final ownerId = ref.watch(currentUserIdProvider);
  if (ownerId == null) return Stream.value(const <CareRecord>[]);
  return ref.watch(careRecordRepositoryProvider).watchRecordsByOwner(ownerId);
});

final schedulesByOwnerProvider = StreamProvider<List<Schedule>>((ref) {
  final ownerId = ref.watch(currentUserIdProvider);
  if (ownerId == null) return Stream.value(const <Schedule>[]);
  return ref.watch(scheduleRepositoryProvider).watchSchedulesByOwner(ownerId);
});

final schedulesByCatProvider = StreamProvider.family<List<Schedule>, String>((
  ref,
  catId,
) {
  final ownerId = ref.watch(currentUserIdProvider);
  if (ownerId == null) return Stream.value(const <Schedule>[]);
  return ref
      .watch(scheduleRepositoryProvider)
      .watchSchedulesByCat(ownerId: ownerId, catId: catId);
});

final class _MissedScheduleIdsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => <String>{};

  void add(String scheduleId) {
    state = {...state, scheduleId};
  }
}

final missedScheduleIdsProvider =
    NotifierProvider<_MissedScheduleIdsNotifier, Set<String>>(
  _MissedScheduleIdsNotifier.new,
);

const String _sessionMessage = 'Login session not found. Please log in again.';
const String _reminderTitle = 'Catlendar Care Reminder';

final class CareActionController extends AsyncNotifier<void> {
  @override
  FutureOr<void> build() {}

  Future<String?> saveGroomingRecords({
    required String catId,
    required List<PastCareInput> inputs,
  }) async {
    final ownerId = ref.read(currentUserIdProvider);
    if (ownerId == null) return _sessionMessage;
    if (inputs.isEmpty) return null;

    final today = AppDateUtils.dateOnly(DateTime.now());
    for (final input in inputs) {
      if (AppDateUtils.isBeforeDay(today, input.performedDate)) {
        return '${careTypeLabel(input.careType, customName: input.customName)}: '
            'date cannot be in the future.';
      }
    }

    final repo = ref.read(careRecordRepositoryProvider);
    final now = DateTime.now();
    final records = [
      for (final input in inputs)
        CareRecord(
          careRecordId: repo.newId(),
          catId: catId,
          ownerId: ownerId,
          careType: input.careType,
          customName: input.customName,
          performedDate: AppDateUtils.dateOnly(input.performedDate),
          createdAt: now,
        ),
    ];
    return _run(() => repo.addRecords(records));
  }

  Future<ScheduleSaveResult> saveSchedules({
    required String catId,
    required String catName,
    required List<ScheduleInput> inputs,
    ReminderOption? reminder,
    List<ReminderOption>? reminders,
  }) async {
    final ownerId = ref.read(currentUserIdProvider);
    if (ownerId == null) return const ScheduleFailed(_sessionMessage);
    if (inputs.isEmpty) {
      return const ScheduleInvalid(['Fill in at least one schedule date.']);
    }

    final activeReminders = (reminders ??
            (reminder != null ? [reminder] : const [ReminderOption.none]))
        .where((o) => o != ReminderOption.none)
        .toSet()
        .toList()
      ..sort((a, b) => (b.daysBefore ?? -1).compareTo(a.daysBefore ?? -1));

    final now = DateTime.now();
    final today = AppDateUtils.dateOnly(now);
    final scheduleRepo = ref.read(scheduleRepositoryProvider);
    final careRepo = ref.read(careRecordRepositoryProvider);

    List<Schedule> activeExisting = const [];
    try {
      final existingSchedules = await scheduleRepo.watchSchedulesByCat(ownerId: ownerId, catId: catId).first.timeout(const Duration(seconds: 5));
      activeExisting = existingSchedules.where((s) => s.isActive).toList();
    } catch (_) {}

    final tomorrow = today.add(const Duration(days: 1));
    final seenKeys = <String>{};
    final errors = <String>[];
    for (final input in inputs) {
      final label = careTypeLabel(input.careType, customName: input.customName);
      final customKey = input.careType == CareType.custom ? (input.customName ?? '').trim().toLowerCase() : '';
      final dateKey = AppDateUtils.formatDate(input.nextDate);
      final key = '${input.careType.value}|$customKey|$dateKey';
      if (!seenKeys.add(key)) { errors.add('Duplicate $label schedule for $dateKey.'); continue; }
      final isDuplicate = activeExisting.any((s) => s.careType == input.careType && AppDateUtils.isSameDay(s.nextDate, input.nextDate) && (input.careType != CareType.custom || (s.customName ?? '').trim().toLowerCase() == customKey));
      if (isDuplicate) { errors.add('$label schedule for $dateKey already exists.'); continue; }
      if (AppDateUtils.isBeforeDay(input.nextDate, tomorrow)) { errors.add('$label: date must be at least 1 day from today (starting tomorrow).'); continue; }
      final last = await careRepo.getLatestRecord(ownerId: ownerId, catId: catId, careType: input.careType, customName: input.customName);
      final error = Validators.dateNotBefore(input.nextDate, last?.performedDate, message: '$label: date cannot be before the last performed date.');
      if (error != null) errors.add(error);
    }
    if (errors.isNotEmpty) return ScheduleInvalid(errors);

    state = const AsyncLoading();
    try {
      final notifications = await _notifications();
      final wantsReminder = activeReminders.isNotEmpty;
      final permissionOk =
          !wantsReminder || await notifications.requestPermission();

      var remindersScheduled = 0;
      final summaryLabels = <String>[];
      for (final input in inputs) {
        final label = careTypeLabel(input.careType, customName: input.customName);
        final notifIds = <String>[];

        if (wantsReminder && permissionOk) {
          for (final opt in activeReminders) {
            final at = ReminderPlanner.reminderAt(
              nextDate: input.nextDate,
              option: opt,
              now: now,
            );
            if (at == null) continue;
            final notifId = notifications.newNotificationId();
            final scheduled = await notifications.scheduleReminder(
              localNotificationId: notifId,
              scheduledAt: at,
              title: _reminderTitle,
              body: '$label for $catName on ${AppDateUtils.formatDate(input.nextDate)}',
            );
            if (scheduled) {
              notifIds.add(notifId);
              remindersScheduled++;
            }
          }
        }

        final schedule = Schedule(
          scheduleId: scheduleRepo.newId(),
          catId: catId,
          ownerId: ownerId,
          careType: input.careType,
          customName: input.customName,
          nextDate: AppDateUtils.dateOnly(input.nextDate),
          reminderOptions:
              wantsReminder ? activeReminders : const [ReminderOption.none],
          localNotificationId: notifIds.isEmpty ? null : notifIds.first,
          localNotificationIds: notifIds,
          isActive: true,
          updatedAt: now,
        );
        await scheduleRepo.createSchedule(schedule);
        summaryLabels.add('$label (${AppDateUtils.formatDate(input.nextDate)})');
      }

      if (wantsReminder && permissionOk && summaryLabels.isNotEmpty) {
        final reminderText =
            activeReminders.map((o) => reminderLabel(o.value)).join(', ');
        await notifications.showImmediateNotification(
          title: 'Active care schedule for $catName',
          body: '${summaryLabels.join(', ')} • Reminder: $reminderText',
        );
      }

      state = const AsyncData(null);
      return ScheduleSaved(
        savedCount: inputs.length,
        remindersScheduled: remindersScheduled,
        reminderDenied: wantsReminder && !permissionOk,
      );
    } catch (error, stack) {
      state = AsyncError(error, stack);
      return ScheduleFailed(AppException.from(error).message);
    }
  }

  Future<String?> completeSchedule(Schedule schedule) => _run(() async {
        if (!schedule.isActive) return;
        final repo = ref.read(careRecordRepositoryProvider);
        final now = DateTime.now();
        final exists = await repo.hasRecordOn(
          ownerId: schedule.ownerId,
          catId: schedule.catId,
          careType: schedule.careType,
          customName: schedule.customName,
          performedDate: schedule.nextDate,
        );
        if (!exists) {
          await repo.addRecord(
            CareRecord(
              careRecordId: repo.newId(),
              catId: schedule.catId,
              ownerId: schedule.ownerId,
              careType: schedule.careType,
              customName: schedule.customName,
              performedDate: schedule.nextDate,
              createdAt: now,
            ),
          );
        }
        await _deactivate(schedule, now);
      });

  Future<String?> resolvePastSchedule({
    required Schedule schedule,
    required bool completed,
  }) async {
    if (completed) {
      return completeSchedule(schedule);
    }
    ref.read(missedScheduleIdsProvider.notifier).add(schedule.scheduleId);
    return _run(() async {
      final repo = ref.read(careRecordRepositoryProvider);
      final now = DateTime.now();
      final baseLabel =
          careTypeLabel(schedule.careType, customName: schedule.customName);
      final missedTag = '$baseLabel [MISSED]';
      final exists = await repo.hasRecordOn(
        ownerId: schedule.ownerId,
        catId: schedule.catId,
        careType: schedule.careType,
        customName: missedTag,
        performedDate: schedule.nextDate,
      );
      if (!exists) {
        await repo.addRecord(
          CareRecord(
            careRecordId: repo.newId(),
            catId: schedule.catId,
            ownerId: schedule.ownerId,
            careType: schedule.careType,
            customName: missedTag,
            performedDate: schedule.nextDate,
            createdAt: now,
          ),
        );
      }
    });
  }

  Future<String?> cancelSchedule(Schedule schedule) => _run(() async {
        if (!schedule.isActive) return;
        await _deactivate(schedule, DateTime.now());
      });

  Future<String?> deleteSchedule(Schedule schedule) => _run(() async {
        final notifications = await _notifications();
        for (final oldId in schedule.allNotificationIds) {
          await notifications.cancelReminder(oldId);
        }
        await ref.read(scheduleRepositoryProvider).deleteSchedule(schedule.scheduleId);
      });

  Future<void> _deactivate(Schedule schedule, DateTime now) async {
    final notifications = await _notifications();
    final oldId = schedule.localNotificationId;
    if (oldId != null) await notifications.cancelReminder(oldId);
    await ref.read(scheduleRepositoryProvider).updateSchedule(
          schedule.copyWith(
            isActive: false,
            clearLocalNotificationId: true,
            updatedAt: now,
          ),
        );
  }

  Future<LocalNotificationService> _notifications() async {
    final service = ref.read(localNotificationServiceProvider);
    await service.initialize();
    return service;
  }

  Future<String?> _run(Future<void> Function() action) async {
    state = const AsyncLoading();
    try {
      await action();
      state = const AsyncData(null);
      return null;
    } catch (error, stack) {
      state = AsyncError(error, stack);
      return AppException.from(error).message;
    }
  }
}

final careActionControllerProvider =
    AsyncNotifierProvider<CareActionController, void>(CareActionController.new);
