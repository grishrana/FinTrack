import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:path_provider/path_provider.dart';

enum TransactionKind { expense, income, lent, borrowed }

enum PaymentMethod { cash, online }

class FinanceTransaction {
  const FinanceTransaction({
    required this.id,
    required this.date,
    required this.amountMinor,
    required this.kind,
    required this.category,
    required this.note,
    required this.updatedAt,
    this.paymentMethod = PaymentMethod.cash,
  });

  final String id;
  final DateTime date;
  final int amountMinor;
  final TransactionKind kind;
  final String category;
  final String note;
  final DateTime updatedAt;
  final PaymentMethod paymentMethod;

  Map<String, Object?> toJson() => {
    'id': id,
    'date': _dayKey(date),
    'amountMinor': amountMinor,
    'kind': kind.name,
    'category': category,
    'note': note,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'paymentMethod': paymentMethod.name,
  };

  factory FinanceTransaction.fromJson(Map<String, dynamic> json) =>
      FinanceTransaction(
        id: json['id'] as String,
        date: DateTime.parse(json['date'] as String),
        amountMinor: json['amountMinor'] as int,
        kind: TransactionKind.values.byName(json['kind'] as String),
        category: json['category'] as String,
        note: json['note'] as String? ?? '',
        updatedAt: DateTime.parse(json['updatedAt'] as String).toLocal(),
        paymentMethod: PaymentMethod.values.byName(
          json['paymentMethod'] as String? ?? 'cash',
        ),
      );
}

class LedgerEvent {
  const LedgerEvent({
    required this.eventId,
    required this.deviceId,
    required this.createdAt,
    required this.transactionId,
    required this.transactionDate,
    this.transaction,
    this.deleted = false,
    this.budgetMinor,
    this.openingBalanceMinor,
    this.expenseCategories,
  });

  final String eventId;
  final String deviceId;
  final DateTime createdAt;
  final String transactionId;
  final DateTime transactionDate;
  final FinanceTransaction? transaction;
  final bool deleted;
  final int? budgetMinor;
  final int? openingBalanceMinor;
  final List<String>? expenseCategories;

  Map<String, Object?> toJson() => {
    'eventId': eventId,
    'deviceId': deviceId,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'transactionId': transactionId,
    'transactionDate': _dayKey(transactionDate),
    'deleted': deleted,
    if (budgetMinor != null) 'budgetMinor': budgetMinor,
    if (openingBalanceMinor != null) 'openingBalanceMinor': openingBalanceMinor,
    if (expenseCategories != null) 'expenseCategories': expenseCategories,
    if (transaction != null) 'transaction': transaction!.toJson(),
  };

  factory LedgerEvent.fromJson(Map<String, dynamic> json) => LedgerEvent(
    eventId: json['eventId'] as String,
    deviceId: json['deviceId'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    transactionId: json['transactionId'] as String,
    transactionDate: DateTime.parse(
      json['transactionDate'] as String? ?? json['createdAt'] as String,
    ),
    transaction: json['transaction'] == null
        ? null
        : FinanceTransaction.fromJson(
            Map<String, dynamic>.from(json['transaction'] as Map),
          ),
    deleted: json['deleted'] as bool? ?? false,
    budgetMinor: json['budgetMinor'] as int?,
    openingBalanceMinor: json['openingBalanceMinor'] as int?,
    expenseCategories: (json['expenseCategories'] as List?)
        ?.whereType<String>()
        .toList(),
  );
}

class FinanceStore {
  FinanceStore({MethodChannel? folderChannel})
    : _folderChannel = folderChannel ?? const MethodChannel('fintrack/folders');

  final MethodChannel _folderChannel;
  late Directory _baseDirectory;
  late String deviceId;
  String? _syncFolder;
  bool _sharedLogMigrationComplete = false;
  int monthlyBudgetMinor = 0;
  int monthlyOpeningBalanceMinor = 0;
  ThemeMode themeMode = ThemeMode.system;
  int accentColorValue = 0xFF183A35;
  bool dailyReminderEnabled = false;
  int dailyReminderHour = 20;
  int dailyReminderMinute = 0;
  String? lastDailyReminderDate;
  List<String> expenseCategories = [
    'Food',
    'Transport',
    'Home',
    'Health',
    'Shopping',
    'Bills',
    'Other',
  ];

  String? get syncFolder => _syncFolder;
  bool get syncConfigured => _syncFolder != null;

  String createTransactionId() => '$deviceId-${_newId()}';

  Future<void> initialize() async {
    _baseDirectory = await getApplicationSupportDirectory();
    await Directory(_localEventsPath).create(recursive: true);

    final settingsFile = File(_join(_baseDirectory.path, 'settings.json'));
    if (await settingsFile.exists()) {
      try {
        final settings =
            jsonDecode(await settingsFile.readAsString())
                as Map<String, dynamic>;
        deviceId = settings['deviceId'] as String? ?? _newId();
        _syncFolder = settings['syncFolder'] as String?;
        _sharedLogMigrationComplete =
            settings['sharedLogMigrationComplete'] as bool? ?? false;
        monthlyBudgetMinor = settings['monthlyBudgetMinor'] as int? ?? 0;
        monthlyOpeningBalanceMinor =
            settings['monthlyOpeningBalanceMinor'] as int? ?? 0;
        themeMode = ThemeMode.values.firstWhere(
          (mode) => mode.name == settings['themeMode'],
          orElse: () => ThemeMode.system,
        );
        accentColorValue = settings['accentColorValue'] as int? ?? 0xFF183A35;
        dailyReminderEnabled =
            settings['dailyReminderEnabled'] as bool? ?? false;
        dailyReminderHour = settings['dailyReminderHour'] as int? ?? 20;
        dailyReminderMinute = settings['dailyReminderMinute'] as int? ?? 0;
        lastDailyReminderDate = settings['lastDailyReminderDate'] as String?;
        final savedCategories = settings['expenseCategories'];
        if (savedCategories is List) {
          expenseCategories = savedCategories.whereType<String>().toList();
          if (!expenseCategories.contains('Other')) {
            expenseCategories.add('Other');
          }
        }
      } on FormatException {
        deviceId = _newId();
      }
    } else {
      deviceId = _newId();
    }
    await _writeSettings();
  }

  String get _localEventsPath => _join(_baseDirectory.path, 'events');

  Future<void> chooseSyncFolder() async {
    String? selected;
    if (Platform.isAndroid) {
      selected = await _folderChannel.invokeMethod<String>('pickFolder');
    } else {
      selected = await FilePicker.getDirectoryPath();
    }
    final selectedFolder = selected;
    if (selectedFolder == null) return;

    if (Platform.isAndroid) {
      await _folderChannel.invokeMethod<void>('prepareSyncFolder', {
        'folderUri': selectedFolder,
      });
    } else {
      final appFolder = Directory(_join(selectedFolder, 'FinTrack'));
      await appFolder.create(recursive: true);
      await File(
        _join(appFolder.path, 'transaction.jsonl'),
      ).create(recursive: true);
    }

    _syncFolder = selectedFolder;
    _sharedLogMigrationComplete = false;
    await _writeSettings();
    await syncNow();
  }

  Future<void> disconnectSync() async {
    _syncFolder = null;
    await _writeSettings();
  }

  Future<void> _writeSettings() async {
    await File(_join(_baseDirectory.path, 'settings.json')).writeAsString(
      jsonEncode({
        'deviceId': deviceId,
        'syncFolder': _syncFolder,
        'sharedLogMigrationComplete': _sharedLogMigrationComplete,
        'monthlyBudgetMinor': monthlyBudgetMinor,
        'monthlyOpeningBalanceMinor': monthlyOpeningBalanceMinor,
        'themeMode': themeMode.name,
        'accentColorValue': accentColorValue,
        'dailyReminderEnabled': dailyReminderEnabled,
        'dailyReminderHour': dailyReminderHour,
        'dailyReminderMinute': dailyReminderMinute,
        'lastDailyReminderDate': lastDailyReminderDate,
        'expenseCategories': expenseCategories,
      }),
      flush: true,
    );
  }

  Future<void> setMonthlyBudget(int amountMinor, {DateTime? month}) async {
    monthlyBudgetMinor = amountMinor;
    final selectedMonth = month ?? DateTime.now();
    await _writeSettings();
    await _appendEvent(
      transactionId: 'budget:${_monthKey(selectedMonth)}',
      transactionDate: DateTime(selectedMonth.year, selectedMonth.month),
      budgetMinor: amountMinor,
    );
  }

  Future<void> setMonthlyOpeningBalance(
    int amountMinor, {
    DateTime? month,
  }) async {
    monthlyOpeningBalanceMinor = amountMinor;
    final selectedMonth = month ?? DateTime.now();
    await _writeSettings();
    await _appendEvent(
      transactionId: 'opening-balance:${_monthKey(selectedMonth)}',
      transactionDate: DateTime(selectedMonth.year, selectedMonth.month),
      openingBalanceMinor: amountMinor,
    );
  }

  Future<void> setThemeMode(ThemeMode value) async {
    themeMode = value;
    await _writeSettings();
  }

  Future<void> setAccentColor(int value) async {
    accentColorValue = value;
    await _writeSettings();
  }

  Future<void> setDailyReminder({
    required bool enabled,
    int? hour,
    int? minute,
  }) async {
    dailyReminderEnabled = enabled;
    if (hour != null) dailyReminderHour = hour;
    if (minute != null) dailyReminderMinute = minute;
    await _writeSettings();
  }

  Future<void> markDailyReminderShown(DateTime date) async {
    lastDailyReminderDate = _dayKey(date);
    await _writeSettings();
  }

  Future<void> addExpenseCategory(String value) async {
    final category = value.trim();
    if (category.isEmpty ||
        expenseCategories.any(
          (existing) => existing.toLowerCase() == category.toLowerCase(),
        )) {
      return;
    }
    expenseCategories = [
      ...expenseCategories.where((c) => c != 'Other'),
      category,
      'Other',
    ];
    await _writeSettings();
    final now = DateTime.now();
    await _appendEvent(
      transactionId: 'settings:expense-categories',
      transactionDate: DateTime(now.year, now.month),
      expenseCategories: expenseCategories,
    );
  }

  Future<void> saveTransaction(
    FinanceTransaction transaction, {
    FinanceTransaction? previous,
  }) async {
    if (previous != null && !_sameMonth(previous.date, transaction.date)) {
      await _appendEvent(
        transactionId: previous.id,
        transactionDate: previous.date,
        deleted: true,
      );
    }
    await _appendEvent(
      transactionId: transaction.id,
      transactionDate: transaction.date,
      transaction: transaction,
    );
  }

  Future<void> _appendEvent({
    required String transactionId,
    required DateTime transactionDate,
    FinanceTransaction? transaction,
    bool deleted = false,
    int? budgetMinor,
    int? openingBalanceMinor,
    List<String>? expenseCategories,
  }) async {
    final event = LedgerEvent(
      eventId: _newId(),
      deviceId: deviceId,
      createdAt: DateTime.now(),
      transactionId: transactionId,
      transactionDate: transactionDate,
      transaction: transaction,
      deleted: deleted,
      budgetMinor: budgetMinor,
      openingBalanceMinor: openingBalanceMinor,
      expenseCategories: expenseCategories,
    );
    await _appendLocal(event);
    if (_syncFolder != null) await _appendRemote(event);
  }

  Future<void> deleteTransaction(FinanceTransaction transaction) async {
    final event = LedgerEvent(
      eventId: _newId(),
      deviceId: deviceId,
      createdAt: DateTime.now(),
      transactionId: transaction.id,
      transactionDate: transaction.date,
      deleted: true,
    );
    await _appendLocal(event);
    if (_syncFolder != null) await _appendRemote(event);
  }

  Future<List<FinanceTransaction>> loadTransactions({
    DateTime? month,
    bool sync = true,
    bool updateBudget = true,
  }) async {
    final selectedMonth = month ?? DateTime.now();
    if (sync) {
      try {
        await syncNow(month: selectedMonth);
      } catch (_) {
        // Local data remains available if a shared folder is temporarily offline.
      }
    }
    final events = await _readLocalEvents(selectedMonth);
    if (updateBudget) {
      final budgetEvents =
          events.where((event) => event.budgetMinor != null).toList()
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      monthlyBudgetMinor = budgetEvents.isEmpty
          ? 0
          : budgetEvents.last.budgetMinor!;
      final openingEvents =
          events.where((event) => event.openingBalanceMinor != null).toList()
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      monthlyOpeningBalanceMinor = openingEvents.isEmpty
          ? 0
          : openingEvents.last.openingBalanceMinor!;
      await _writeSettings();
    }
    final latest = <String, LedgerEvent>{};
    for (final event in events) {
      final previous = latest[event.transactionId];
      if (previous == null || _isLater(event, previous)) {
        latest[event.transactionId] = event;
      }
    }
    return latest.values
        .where((event) => !event.deleted && event.transaction != null)
        .map((event) => event.transaction!)
        .toList()
      ..sort((a, b) {
        final dateOrder = b.date.compareTo(a.date);
        return dateOrder != 0 ? dateOrder : b.updatedAt.compareTo(a.updatedAt);
      });
  }

  Future<Set<DateTime>> loadExpenseDays() async {
    final events = await _readAllEventFiles(Directory(_localEventsPath));
    final folder = _syncFolder;
    if (folder != null) {
      events.addAll(await _readAllRemoteEvents());
    }

    final latest = <String, LedgerEvent>{};
    for (final event in events) {
      final previous = latest[event.transactionId];
      if (previous == null || _isLater(event, previous)) {
        latest[event.transactionId] = event;
      }
    }

    return latest.values
        .where(
          (event) =>
              !event.deleted &&
              event.transaction?.kind == TransactionKind.expense,
        )
        .map((event) {
          final date = event.transaction!.date;
          return DateTime(date.year, date.month, date.day);
        })
        .toSet();
  }

  Future<List<String>> loadFrequentNotes({int limit = 8}) async {
    final latest = <String, LedgerEvent>{};
    final root = Directory(_localEventsPath);
    if (!await root.exists()) return const [];
    await for (final device in root.list(followLinks: false)) {
      if (device is! Directory) continue;
      await for (final file in device.list(followLinks: false)) {
        if (file is! File || !file.path.endsWith('.jsonl')) continue;
        for (final event in _parseLines(await file.readAsLines())) {
          final previous = latest[event.transactionId];
          if (previous == null || _isLater(event, previous)) {
            latest[event.transactionId] = event;
          }
        }
      }
    }

    final counts = <String, int>{};
    final recency = <String, DateTime>{};
    final spellings = <String, String>{};
    for (final event in latest.values) {
      final transaction = event.transaction;
      if (event.deleted || transaction == null) continue;
      final note = transaction.note.trim();
      if (note.isEmpty) continue;
      final key = note.toLowerCase();
      counts.update(key, (count) => count + 1, ifAbsent: () => 1);
      final previous = recency[key];
      if (previous == null || transaction.updatedAt.isAfter(previous)) {
        recency[key] = transaction.updatedAt;
        spellings[key] = note;
      }
    }
    final keys = counts.keys.toList()
      ..sort((left, right) {
        final frequency = counts[right]!.compareTo(counts[left]!);
        if (frequency != 0) return frequency;
        final newest = recency[right]!.compareTo(recency[left]!);
        return newest != 0 ? newest : left.compareTo(right);
      });
    return keys.take(limit).map((key) => spellings[key]!).toList();
  }

  Future<void> syncNow({DateTime? month}) async {
    if (_syncFolder == null) return;
    final selectedMonth = month ?? DateTime.now();
    try {
      if (!_sharedLogMigrationComplete) {
        await _migrateToSharedTransactionFile();
        _sharedLogMigrationComplete = true;
        await _writeSettings();
      }
      final remote = await _readRemoteEvents(selectedMonth);
      final local = await _readLocalEvents(selectedMonth);
      final localIds = local.map((event) => event.eventId).toSet();
      final remoteIds = remote.map((event) => event.eventId).toSet();

      final appendedLocal = <String>{...localIds};
      for (final event in remote) {
        if (appendedLocal.add(event.eventId)) await _appendLocal(event);
      }
      for (final event in local) {
        if (event.deviceId == deviceId && !remoteIds.contains(event.eventId)) {
          await _appendRemote(event);
        }
      }
      if (_sameMonth(selectedMonth, DateTime.now())) {
        final categoryEvents =
            [
                ...local,
                ...remote,
              ].where((event) => event.expenseCategories != null).toList()
              ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        if (categoryEvents.isNotEmpty) {
          expenseCategories = categoryEvents.last.expenseCategories!;
          await _writeSettings();
        }
      }
    } on FileSystemException {
      rethrow;
    }
  }

  Future<List<LedgerEvent>> _readLocalEvents(DateTime month) async {
    final root = Directory(_localEventsPath);
    if (!await root.exists()) return const [];
    final result = <LedgerEvent>[];
    final fileName = '${_monthKey(month)}.jsonl';
    await for (final entity in root.list(followLinks: false)) {
      if (entity is Directory) {
        final file = File(_join(entity.path, fileName));
        if (await file.exists()) {
          result.addAll(_parseLines(await file.readAsLines()));
        }
      }
    }
    return result;
  }

  Future<List<LedgerEvent>> _readAllEventFiles(Directory root) async {
    if (!await root.exists()) return [];
    final result = <LedgerEvent>[];
    await for (final device in root.list(followLinks: false)) {
      if (device is! Directory) continue;
      await for (final file in device.list(followLinks: false)) {
        if (file is! File ||
            (!file.path.endsWith('.jsonl') &&
                !file.path.endsWith('.jsonl.txt'))) {
          continue;
        }
        result.addAll(_parseLines(await file.readAsLines()));
      }
    }
    return result;
  }

  Future<List<LedgerEvent>> _readRemoteEvents(DateTime month) async {
    final folder = _syncFolder;
    if (folder == null) return const [];
    final result = <LedgerEvent>[];
    if (Platform.isAndroid) {
      final logs =
          await _folderChannel.invokeMapMethod<String, String>('readLogs', {
            'folderUri': folder,
            'fileName': '${_monthKey(month)}.jsonl',
          }) ??
          const <String, String>{};
      result.addAll(
        logs.values.expand((contents) => _parseLines(contents.split('\n'))),
      );
    } else {
      result.addAll(await _readFlatRemoteEvents());
      final eventsRoot = Directory(_join(folder, 'FinTrack', 'events'));
      if (await eventsRoot.exists()) {
        final fileName = '${_monthKey(month)}.jsonl';
        await for (final entity in eventsRoot.list(followLinks: false)) {
          if (entity is Directory) {
            for (final candidateName in [fileName, '$fileName.txt']) {
              final file = File(_join(entity.path, candidateName));
              if (await file.exists()) {
                result.addAll(_parseLines(await file.readAsLines()));
              }
            }
          }
        }
      }
    }
    return result
        .where((event) => _sameMonth(event.transactionDate, month))
        .toList();
  }

  Future<List<LedgerEvent>> _readFlatRemoteEvents() async {
    final folder = _syncFolder;
    if (folder == null) return const [];
    if (Platform.isAndroid) {
      final logs =
          await _folderChannel.invokeMapMethod<String, String>('readAllLogs', {
            'folderUri': folder,
          }) ??
          const <String, String>{};
      return logs.entries
          .where((entry) => entry.key.startsWith('transaction.jsonl@'))
          .expand((entry) => _parseLines(entry.value.split('\n')))
          .toList();
    }
    final file = File(_join(folder, 'FinTrack', 'transaction.jsonl'));
    if (!await file.exists()) return const [];
    return _parseLines(await file.readAsLines());
  }

  Future<List<LedgerEvent>> _readAllRemoteEvents() async {
    final folder = _syncFolder;
    if (folder == null) return const [];
    if (Platform.isAndroid) {
      final logs =
          await _folderChannel.invokeMapMethod<String, String>('readAllLogs', {
            'folderUri': folder,
          }) ??
          const <String, String>{};
      return logs.values
          .expand((contents) => _parseLines(contents.split('\n')))
          .toList();
    }
    final result = await _readFlatRemoteEvents();
    result.addAll(
      await _readAllEventFiles(Directory(_join(folder, 'FinTrack', 'events'))),
    );
    return result;
  }

  Future<void> _migrateToSharedTransactionFile() async {
    final flatIds = (await _readFlatRemoteEvents())
        .map((event) => event.eventId)
        .toSet();
    final existingEvents = [
      ...await _readAllRemoteEvents(),
      ...await _readAllEventFiles(Directory(_localEventsPath)),
    ];
    for (final event in existingEvents) {
      if (flatIds.add(event.eventId)) await _appendRemote(event);
    }
  }

  Future<void> _appendLocal(LedgerEvent event) async {
    final directory = Directory(_join(_localEventsPath, event.deviceId));
    await directory.create(recursive: true);
    final file = File(
      _join(directory.path, '${_monthKey(event.transactionDate)}.jsonl'),
    );
    await file.writeAsString(
      '${jsonEncode(event.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  Future<void> _appendRemote(LedgerEvent event) async {
    final folder = _syncFolder;
    if (folder == null) return;
    if (Platform.isAndroid) {
      await _folderChannel.invokeMethod<void>('appendEvent', {
        'folderUri': folder,
        'line': '${jsonEncode(event.toJson())}\n',
      });
      return;
    }
    final line = utf8.encode('${jsonEncode(event.toJson())}\n');
    final directory = Directory(_join(folder, 'FinTrack'));
    await directory.create(recursive: true);
    await File(
      _join(directory.path, 'transaction.jsonl'),
    ).writeAsBytes(line, mode: FileMode.append, flush: true);
  }

  List<LedgerEvent> _parseLines(Iterable<String> lines) {
    final events = <LedgerEvent>[];
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        events.add(
          LedgerEvent.fromJson(jsonDecode(line) as Map<String, dynamic>),
        );
      } on FormatException {
        // A trailing partial line from an interrupted append is ignored.
      } on TypeError {
        // Ignore an event written by an incompatible or damaged file.
      } on ArgumentError {
        // Ignore an event with an unknown enum value.
      }
    }
    return events;
  }

  bool _isLater(LedgerEvent candidate, LedgerEvent previous) {
    final order = candidate.createdAt.compareTo(previous.createdAt);
    return order > 0 ||
        (order == 0 && candidate.eventId.compareTo(previous.eventId) > 0);
  }

  String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}-${Random.secure().nextInt(1 << 32).toRadixString(16)}';
}

String _dayKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _monthKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';

bool _sameMonth(DateTime left, DateTime right) =>
    left.year == right.year && left.month == right.month;

String _join(String first, [String? second, String? third, String? fourth]) {
  final parts = [first, second, third, fourth].whereType<String>();
  return parts.join(Platform.pathSeparator);
}
