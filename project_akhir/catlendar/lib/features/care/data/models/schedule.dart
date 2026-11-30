import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:catlendar/core/constants/firestore_fields.dart';
import 'package:catlendar/core/utils/firestore_converters.dart';
import 'package:catlendar/features/care/data/models/care_type.dart';
import 'package:catlendar/features/care/data/models/reminder_option.dart';

/// Entitas SCHEDULE: jadwal perawatan berikutnya.
///
/// Mendukung beberapa jadwal aktif per jenis perawatan selama tanggalnya berbeda,
/// serta satu atau lebih opsi pengingat (reminderOptions).
class Schedule {
  Schedule({
    required this.scheduleId,
    required this.catId,
    required this.ownerId,
    required this.careType,
    this.customName,
    required this.nextDate,
    ReminderOption reminderOption = ReminderOption.none,
    List<ReminderOption>? reminderOptions,
    this.localNotificationId,
    List<String>? localNotificationIds,
    this.isActive = true,
    required this.updatedAt,
  })  : reminderOptions = _normalizeOptions(reminderOptions, reminderOption),
        localNotificationIds = List.unmodifiable(
          localNotificationIds ??
              (localNotificationId != null ? [localNotificationId] : const []),
        );

  static List<ReminderOption> _normalizeOptions(
    List<ReminderOption>? list,
    ReminderOption fallback,
  ) {
    if (list != null) {
      final filtered = list.where((o) => o != ReminderOption.none).toSet().toList();
      if (filtered.isEmpty) return const [ReminderOption.none];
      filtered.sort((a, b) => (b.daysBefore ?? -1).compareTo(a.daysBefore ?? -1));
      return List.unmodifiable(filtered);
    }
    return List.unmodifiable([fallback]);
  }

  final String scheduleId;
  final String catId;
  final String ownerId;
  final CareType careType;

  /// Diisi jika careType == CareType.custom.
  final String? customName;

  final DateTime nextDate;
  final List<ReminderOption> reminderOptions;

  /// Opsi pengingat utama (kompatibel dengan kolom tunggal reminder_option ERD).
  ReminderOption get reminderOption =>
      reminderOptions.isEmpty ? ReminderOption.none : reminderOptions.first;

  /// ID string untuk membatalkan notifikasi lokal lama. Null jika tidak ada pengingat.
  final String? localNotificationId;
  final List<String> localNotificationIds;
  final bool isActive;
  final DateTime updatedAt;

  List<String> get allNotificationIds => {
        if (localNotificationId != null) localNotificationId!,
        ...localNotificationIds,
      }.toList();

  Schedule copyWith({
    DateTime? nextDate,
    ReminderOption? reminderOption,
    List<ReminderOption>? reminderOptions,
    String? localNotificationId,
    List<String>? localNotificationIds,
    bool clearLocalNotificationId = false,
    bool? isActive,
    DateTime? updatedAt,
  }) {
    return Schedule(
      scheduleId: scheduleId,
      catId: catId,
      ownerId: ownerId,
      careType: careType,
      customName: customName,
      nextDate: nextDate ?? this.nextDate,
      reminderOption: reminderOption ?? this.reminderOption,
      reminderOptions: reminderOptions ??
          (reminderOption != null ? [reminderOption] : this.reminderOptions),
      localNotificationId: clearLocalNotificationId
          ? null
          : (localNotificationId ?? this.localNotificationId),
      localNotificationIds: clearLocalNotificationId
          ? const []
          : (localNotificationIds ?? this.localNotificationIds),
      isActive: isActive ?? this.isActive,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory Schedule.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    if (data == null) {
      throw FormatException('Dokumen SCHEDULE/${doc.id} kosong atau tidak ada');
    }
    return Schedule.fromMap({...data, FirestoreFields.scheduleId: doc.id});
  }

  factory Schedule.fromMap(Map<String, dynamic> map) {
    final primary = ReminderOption.fromValue(
      map.readRequiredString(FirestoreFields.reminderOption),
    );
    final rawOptions = map['reminder_options'];
    final parsedOptions = rawOptions is List
        ? rawOptions
            .whereType<String>()
            .map(ReminderOption.fromValue)
            .toList()
        : null;

    final primaryNotif = map.readString(FirestoreFields.localNotificationId);
    final rawNotifs = map['local_notification_ids'];
    final parsedNotifs = rawNotifs is List
        ? rawNotifs.whereType<String>().toList()
        : null;

    return Schedule(
      scheduleId: map.readRequiredString(FirestoreFields.scheduleId),
      catId: map.readRequiredString(FirestoreFields.catId),
      ownerId: map.readRequiredString(FirestoreFields.ownerId),
      careType: CareType.fromValue(
        map.readRequiredString(FirestoreFields.careType),
      ),
      customName: map.readString(FirestoreFields.customName),
      nextDate: map.readRequiredDate(FirestoreFields.nextDate),
      reminderOption: primary,
      reminderOptions: parsedOptions,
      localNotificationId: primaryNotif,
      localNotificationIds: parsedNotifs,
      isActive: map.readBool(FirestoreFields.isActive, defaultValue: true),
      updatedAt: map.readRequiredDateTime(FirestoreFields.updatedAt),
    );
  }

  Map<String, dynamic> toFirestore() => toMap();

  Map<String, dynamic> toMap() => {
        FirestoreFields.scheduleId: scheduleId,
        FirestoreFields.catId: catId,
        FirestoreFields.ownerId: ownerId,
        FirestoreFields.careType: careType.value,
        FirestoreFields.customName: customName,
        FirestoreFields.nextDate: dateOnlyToTimestamp(nextDate),
        FirestoreFields.reminderOption: reminderOption.value,
        if (reminderOptions.length > 1)
          'reminder_options': reminderOptions.map((e) => e.value).toList(),
        FirestoreFields.localNotificationId: localNotificationId,
        if (localNotificationIds.length > 1)
          'local_notification_ids': localNotificationIds,
        FirestoreFields.isActive: isActive,
        FirestoreFields.updatedAt: dateTimeToTimestamp(updatedAt),
      };
}
