import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart'
    show ShadBorder, ShadButton, ShadCard, ShadTheme, ShadThemeData;

import 'reminder_service.dart';
import 'store.dart';

const _evergreen = Color(0xFF183A35);
const _mist = Color(0xFFE8F0E9);
const _paper = Color(0xFFFAF8F1);
const _vermilion = Color(0xFFD8573F);
const _ink = Color(0xFF182320);
const _muted = Color(0xFF65736E);
const _allCategoryMenuValue = '\u0000all_categories';

enum _PaymentFilterChoice { all, cash, online }

final ValueNotifier<ThemeMode> _appThemeMode = ValueNotifier(ThemeMode.system);
final ValueNotifier<Color> _appAccentColor = ValueNotifier(_evergreen);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FinTrackApp());
}

class FinTrackApp extends StatelessWidget {
  const FinTrackApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_appThemeMode, _appAccentColor]),
      builder: (context, _) {
        final accent = _appAccentColor.value;
        // Keep the canvas visibly lighter than the accent while letting the
        // selected hue subtly carry through the app background.
        final lightCanvas = Color.lerp(_paper, accent, .055)!;
        final light = ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.light,
          surface: lightCanvas,
          primary: accent,
          secondary: const Color(0xFF7B9B89),
          error: _vermilion,
        );
        final dark = ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.dark,
          primary: accent,
          secondary: const Color(0xFFE0B89D),
          error: const Color(0xFFFFB4A5),
        );
        return MaterialApp(
          title: 'FinTrack',
          debugShowCheckedModeBanner: false,
          themeMode: _appThemeMode.value,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: light,
            scaffoldBackgroundColor: lightCanvas,
            appBarTheme: AppBarTheme(
              backgroundColor: lightCanvas,
              foregroundColor: _ink,
              centerTitle: false,
              surfaceTintColor: Colors.transparent,
            ),
            cardTheme: CardThemeData(
              color: Colors.white.withValues(alpha: .78),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFFE3E9E3)),
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 52),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: Colors.white.withValues(alpha: .52),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFFDDE6DE)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: accent, width: 1.5),
              ),
            ),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            colorScheme: dark,
            cardTheme: CardThemeData(
              elevation: 0,
              color: const Color(0xFF1D2926).withValues(alpha: .82),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: dark.outlineVariant),
              ),
            ),
          ),
          home: const FinanceHome(),
        );
      },
    );
  }
}

class FinanceHome extends StatefulWidget {
  const FinanceHome({super.key});

  @override
  State<FinanceHome> createState() => _FinanceHomeState();
}

class _FinanceHomeState extends State<FinanceHome> with WidgetsBindingObserver {
  final _store = FinanceStore();
  final _reminderService = DailyExpenseReminderService();
  Timer? _syncTimer;
  List<FinanceTransaction> _transactions = const [];
  List<String> _frequentNotes = const [];
  Set<DateTime> _expenseDays = const {};
  final Set<String> _selectedTransactions = {};
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  int _selectedPage = 0;
  bool _ready = false;
  bool _syncing = false;
  bool _syncHadError = false;
  bool _isForeground = true;
  bool _refreshPending = false;
  bool _reminderReady = false;
  bool _checkingReminder = false;
  bool _sheetView = true;
  String? _categoryFilter;
  PaymentMethod? _paymentModeFilter;
  String? _creditCategoryFilter;
  PaymentMethod? _creditPaymentModeFilter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_ready || !_isForeground) return;
      if (_store.syncConfigured && !_syncing) {
        _reload();
      }
      _checkDesktopReminder();
    });
    _initialize();
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
    if (_isForeground && _ready) {
      if (_store.syncConfigured) _reload();
      _refreshExpenseDays();
      _checkDesktopReminder();
    }
  }

  Future<void> _initialize() async {
    await _store.initialize();
    _appThemeMode.value = _store.themeMode;
    _appAccentColor.value = Color(_store.accentColorValue);
    try {
      await _reminderService.initialize();
      _reminderReady = true;
      if (_store.dailyReminderEnabled) {
        await _reminderService.scheduleDaily(
          hour: _store.dailyReminderHour,
          minute: _store.dailyReminderMinute,
        );
      }
    } catch (_) {
      _reminderReady = false;
    }
    _frequentNotes = await _store.loadFrequentNotes();
    await _reload();
    await _refreshExpenseDays();
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _refreshExpenseDays() async {
    try {
      final days = await _store.loadExpenseDays();
      if (mounted) setState(() => _expenseDays = days);
    } catch (_) {
      // Keep the last known streak when the shared folder is unavailable.
    }
  }

  Future<void> _checkDesktopReminder() async {
    if (Platform.isAndroid ||
        !_reminderReady ||
        !_store.dailyReminderEnabled ||
        _checkingReminder) {
      return;
    }
    final now = DateTime.now();
    if (now.hour * 60 + now.minute <
        _store.dailyReminderHour * 60 + _store.dailyReminderMinute) {
      return;
    }
    final today = DateTime(now.year, now.month, now.day);
    final todayKey = _localDayKey(today);
    if (_store.lastDailyReminderDate == todayKey) return;

    _checkingReminder = true;
    try {
      if (!_expenseDays.contains(today)) {
        await _reminderService.showWhileAppIsOpen();
      }
      await _store.markDailyReminderShown(today);
    } catch (_) {
      // A disabled OS notification service should not interrupt expense entry.
      try {
        await _store.markDailyReminderShown(today);
      } catch (_) {
        // The reminder can retry if local settings could not be saved.
      }
    } finally {
      _checkingReminder = false;
    }
  }

  Future<void> _setDailyReminder(bool enabled) async {
    try {
      if (!_reminderReady) {
        await _reminderService.initialize();
        _reminderReady = true;
      }
      if (enabled && !await _reminderService.requestPermission()) {
        _showMessage('Allow notifications to turn on daily reminders.');
        return;
      }
      if (enabled) {
        await _reminderService.scheduleDaily(
          hour: _store.dailyReminderHour,
          minute: _store.dailyReminderMinute,
        );
      } else {
        await _reminderService.cancelDaily();
      }
      await _store.setDailyReminder(enabled: enabled);
      if (mounted) setState(() {});
      if (enabled) _checkDesktopReminder();
    } catch (_) {
      _showMessage('Could not update the daily reminder.');
    }
  }

  Future<void> _chooseDailyReminderTime() async {
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: _store.dailyReminderHour,
        minute: _store.dailyReminderMinute,
      ),
    );
    if (selected == null) return;
    try {
      if (_store.dailyReminderEnabled) {
        await _reminderService.scheduleDaily(
          hour: selected.hour,
          minute: selected.minute,
        );
      }
      await _store.setDailyReminder(
        enabled: _store.dailyReminderEnabled,
        hour: selected.hour,
        minute: selected.minute,
      );
      if (mounted) setState(() {});
    } catch (_) {
      _showMessage('Could not update the reminder time.');
    }
  }

  Future<void> _reload({bool showStatus = false}) async {
    if (_syncing) {
      _refreshPending = true;
      return;
    }
    if (!mounted) return;
    setState(() => _syncing = true);
    var syncFailed = false;
    try {
      final currentMonth = DateTime.now();
      if (!_inMonth(_month, currentMonth)) {
        await _store.syncNow(month: currentMonth);
      }
      await _store.syncNow(month: _month);
    } catch (_) {
      syncFailed = true;
    }
    var loaded = _transactions;
    try {
      loaded = await _store.loadTransactions(month: _month, sync: false);
    } catch (_) {
      syncFailed = true;
    }
    if (!mounted) return;
    setState(() {
      _transactions = loaded;
      _syncing = false;
      _syncHadError = syncFailed;
    });
    final refreshAgain = _refreshPending;
    _refreshPending = false;
    if (refreshAgain) unawaited(_reload());
    if (showStatus) {
      await _refreshExpenseDays();
      _showMessage(
        syncFailed
            ? 'Local data is safe. The shared folder could not be reached.'
            : _store.syncConfigured
            ? 'Shared folder refreshed.'
            : 'Saved on this device. Add a Syncthing folder in Settings to sync.',
      );
    }
  }

  Future<void> _openEntryForm({
    FinanceTransaction? current,
    TransactionKind initialKind = TransactionKind.expense,
  }) async {
    final isDesktop = MediaQuery.sizeOf(context).width >= 1100;
    final value = await showDialog<FinanceTransaction>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isDesktop ? 640 : 460,
            maxHeight: MediaQuery.sizeOf(context).height * .88,
          ),
          child: TransactionForm(
            existing: current,
            initialKind: initialKind,
            expenseCategories: _store.expenseCategories,
            noteSuggestions: _frequentNotes,
            idFactory: _store.createTransactionId,
          ),
        ),
      ),
    );
    if (value == null) return;
    if (!mounted) return;
    setState(() => _month = DateTime(value.date.year, value.date.month));
    try {
      await _store.saveTransaction(value, previous: current);
      _frequentNotes = await _store.loadFrequentNotes();
      await _reload();
      await _refreshExpenseDays();
      _showMessage(
        current == null
            ? '${_kindLabel(value.kind)} saved.'
            : 'Transaction updated.',
      );
    } catch (_) {
      await _reload();
      await _refreshExpenseDays();
      _showMessage(
        'Saved locally. It will sync when the shared folder is ready.',
      );
    }
  }

  Future<void> _removeTransaction(FinanceTransaction transaction) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this transaction?'),
        content: const Text(
          'This change will also sync to your other devices.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (shouldDelete != true) return;
    try {
      await _store.deleteTransaction(transaction);
      _selectedTransactions.remove(transaction.id);
      await _reload();
      await _refreshExpenseDays();
      _showMessage('Transaction deleted.');
    } catch (_) {
      await _reload();
      await _refreshExpenseDays();
      _showMessage(
        'Deleted locally. It will sync when the shared folder is ready.',
      );
    }
  }

  void _setTransactionSelected(String id, bool selected) {
    setState(() {
      if (selected) {
        _selectedTransactions.add(id);
      } else {
        _selectedTransactions.remove(id);
      }
    });
  }

  Future<void> _deleteSelectedTransactions(
    List<FinanceTransaction> selected,
  ) async {
    if (selected.isEmpty) return;
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Delete ${selected.length} transaction${selected.length == 1 ? '' : 's'}?',
        ),
        content: const Text(
          'This change will also sync to your other devices.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (shouldDelete != true) return;
    try {
      for (final transaction in selected) {
        await _store.deleteTransaction(transaction);
      }
      setState(() => _selectedTransactions.clear());
      await _reload();
      await _refreshExpenseDays();
      _showMessage(
        '${selected.length} transaction${selected.length == 1 ? '' : 's'} deleted.',
      );
    } catch (_) {
      await _reload();
      await _refreshExpenseDays();
      _showMessage('Some selected transactions may have been deleted locally.');
    }
  }

  Future<void> _editSelectedTransaction(FinanceTransaction transaction) async {
    setState(() => _selectedTransactions.remove(transaction.id));
    await _openEntryForm(current: transaction);
  }

  Future<void> _exportCsv({required bool wholeYear}) async {
    try {
      final transactions = <FinanceTransaction>[];
      final months = wholeYear
          ? List.generate(12, (index) => DateTime(_month.year, index + 1))
          : [_month];
      for (final month in months) {
        await _store.syncNow(month: month);
        transactions.addAll(
          await _store.loadTransactions(
            month: month,
            sync: false,
            updateBudget: false,
          ),
        );
      }
      transactions.sort((a, b) {
        final dateOrder = a.date.compareTo(b.date);
        return dateOrder != 0 ? dateOrder : a.updatedAt.compareTo(b.updatedAt);
      });
      final csv = _transactionsToCsv(transactions);
      final fileName = wholeYear
          ? 'FinTrack-${_month.year}.csv'
          : 'FinTrack-${_month.year}-${_month.month.toString().padLeft(2, '0')}.csv';
      final outputPath = await FilePicker.saveFile(
        dialogTitle: 'Export transactions as CSV',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['csv'],
        bytes: Uint8List.fromList(utf8.encode('\uFEFF$csv')),
      );
      if (outputPath != null) {
        _showMessage('CSV exported with ${transactions.length} transactions.');
      }
    } catch (_) {
      _showMessage('Could not export the CSV file.');
    }
  }

  Future<void> _configureSync() async {
    try {
      await _store.chooseSyncFolder();
      await _reload();
      if (_store.syncConfigured) {
        _showMessage(
          'FinTrack folder created. Syncthing will transfer changes between devices.',
        );
      }
    } catch (_) {
      _showMessage(
        'Could not open that folder. Your local transactions are safe.',
      );
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _changeMonth(int amount) {
    _selectedTransactions.clear();
    setState(() {
      _month = DateTime(_month.year, _month.month + amount);
      _categoryFilter = null;
      _creditCategoryFilter = null;
    });
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 840;
    final desktop = width >= 1100;
    final pages = [
      _transactionsPage(),
      _summaryPage(),
      _creditsPage(),
      _settingsPage(),
    ];

    return Scaffold(
      appBar: desktop
          ? null
          : AppBar(
              titleSpacing: wide ? 28 : 20,
              title: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.savings_outlined,
                      size: 20,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Text(
                    'FinTrack',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                    ),
                  ),
                ],
              ),
              actions: [
                if (_store.syncConfigured)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: IconButton(
                      tooltip: 'Refresh shared folder',
                      onPressed: _syncing
                          ? null
                          : () => _reload(showStatus: true),
                      icon: _syncing
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              _syncHadError
                                  ? Icons.cloud_off_outlined
                                  : Icons.sync,
                              color: _syncHadError ? _vermilion : _evergreen,
                            ),
                    ),
                  ),
              ],
            ),
      body: desktop
          ? ShadTheme(
              data: ShadThemeData(
                brightness: Theme.of(context).brightness,
                radius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  _desktopSidebar(),
                  Expanded(
                    child: Column(
                      children: [
                        _desktopHeader(),
                        Expanded(child: _animatedPage(pages)),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : wide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: _selectedPage,
                  onDestinationSelected: (index) =>
                      setState(() => _selectedPage = index),
                  labelType: NavigationRailLabelType.all,
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.receipt_long_outlined),
                      selectedIcon: Icon(Icons.receipt_long),
                      label: Text('Transactions'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.insights_outlined),
                      selectedIcon: Icon(Icons.insights),
                      label: Text('Summary'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.credit_score_outlined),
                      selectedIcon: Icon(Icons.credit_score),
                      label: Text('Credits'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.tune_outlined),
                      selectedIcon: Icon(Icons.tune),
                      label: Text('Settings'),
                    ),
                  ],
                ),
                Expanded(child: _animatedPage(pages)),
              ],
            )
          : _animatedPage(pages),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _selectedPage,
              onDestinationSelected: (index) =>
                  setState(() => _selectedPage = index),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: 'Transactions',
                ),
                NavigationDestination(
                  icon: Icon(Icons.credit_score_outlined),
                  selectedIcon: Icon(Icons.credit_score),
                  label: 'Credits',
                ),
                NavigationDestination(
                  icon: Icon(Icons.insights_outlined),
                  selectedIcon: Icon(Icons.insights),
                  label: 'Summary',
                ),
                NavigationDestination(
                  icon: Icon(Icons.tune_outlined),
                  selectedIcon: Icon(Icons.tune),
                  label: 'Settings',
                ),
              ],
            ),
      floatingActionButton: !wide && _selectedPage == 0
          ? FloatingActionButton.extended(
              onPressed: _openEntryForm,
              icon: const Icon(Icons.add),
              label: const Text('Add expense'),
            )
          : null,
    );
  }

  Widget _animatedPage(List<Widget> pages) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 230),
      reverseDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(.012, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey(_selectedPage),
        child: pages[_selectedPage],
      ),
    );
  }

  Widget _desktopSidebar() {
    final colorScheme = Theme.of(context).colorScheme;
    const destinations = [
      (Icons.receipt_long_outlined, Icons.receipt_long, 'Transactions'),
      (Icons.insights_outlined, Icons.insights, 'Summary'),
      (Icons.credit_score_outlined, Icons.credit_score, 'Credits'),
      (Icons.tune_outlined, Icons.tune, 'Settings'),
    ];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 196,
      margin: const EdgeInsets.fromLTRB(8, 8, 0, 8),
      decoration: BoxDecoration(
        color: isDark ? colorScheme.surfaceContainerLow : Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(
            alpha: isDark ? .65 : .8,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? .08 : .035),
            blurRadius: 16,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colorScheme.primary,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.savings_outlined,
                    size: 19,
                    color: colorScheme.onPrimary,
                  ),
                ),
                const SizedBox(width: 9),
                Text(
                  'FinTrack',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.3,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 34),
            Padding(
              padding: const EdgeInsets.only(left: 10, bottom: 9),
              child: Text(
                'WORKSPACE',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: _muted,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .5,
                ),
              ),
            ),
            for (var index = 0; index < destinations.length; index++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: _DesktopNavItem(
                  icon: destinations[index].$1,
                  selectedIcon: destinations[index].$2,
                  label: destinations[index].$3,
                  selected: _selectedPage == index,
                  onTap: () => setState(() => _selectedPage = index),
                ),
              ),
            const Spacer(),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 12, 2, 2),
              child: Row(
                children: [
                  Icon(
                    _store.syncConfigured
                        ? Icons.folder_shared_outlined
                        : Icons.lock_outline,
                    size: 15,
                    color: _muted,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _store.syncConfigured
                          ? 'Syncthing folder'
                          : 'Stored on this device',
                      style: Theme.of(
                        context,
                      ).textTheme.labelSmall?.copyWith(color: _muted),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _desktopHeader() {
    final title = switch (_selectedPage) {
      0 => 'Transactions',
      1 => 'Summary',
      2 => 'Credits',
      _ => 'Settings',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'Workspace',
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: _muted),
              ),
              Icon(Icons.chevron_right, size: 16, color: _muted),
              Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _syncing ? null : () => _reload(showStatus: true),
                icon: _syncing
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _syncHadError ? Icons.cloud_off_outlined : Icons.sync,
                        size: 17,
                      ),
                label: Text(
                  _syncing
                      ? 'Syncing'
                      : _syncHadError
                      ? 'Sync issue'
                      : 'Sync',
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.7,
                  ),
                ),
              ),
              if (_selectedPage == 0 ||
                  _selectedPage == 1 ||
                  _selectedPage == 2)
                _desktopMonthControls(),
              if (_selectedPage == 0) ...[
                const SizedBox(width: 10),
                ShadButton(
                  onPressed: _openEntryForm,
                  leading: const Icon(Icons.add, size: 18),
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  child: const Text('Add expense'),
                ),
              ] else if (_selectedPage == 2) ...[
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: () =>
                      _openEntryForm(initialKind: TransactionKind.lent),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add credit record'),
                ),
              ],
            ],
          ),
          if (_selectedPage < 3) ...[
            const SizedBox(height: 1),
            Text(
              'Your month, at a glance',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: _muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _desktopMonthControls() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton.filledTonal(
        tooltip: 'Previous month',
        visualDensity: VisualDensity.compact,
        onPressed: () => _changeMonth(-1),
        icon: const Icon(Icons.chevron_left),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          _monthName(_month),
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
      IconButton.filledTonal(
        tooltip: 'Next month',
        visualDensity: VisualDensity.compact,
        onPressed: () => _changeMonth(1),
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );

  Widget _transactionsPage() {
    final monthEntries = _transactions
        .where((transaction) => _inMonth(transaction.date, _month))
        .toList();
    final categories =
        monthEntries.map((transaction) => transaction.category).toSet().toList()
          ..sort();
    final visible = monthEntries.where((transaction) {
      if (_categoryFilter != null && transaction.category != _categoryFilter) {
        return false;
      }
      return _paymentModeFilter == null ||
          transaction.paymentMethod == _paymentModeFilter;
    }).toList();
    final income = _total(monthEntries, TransactionKind.income);
    final expenses = _total(monthEntries, TransactionKind.expense);
    final selected = visible
        .where((transaction) => _selectedTransactions.contains(transaction.id))
        .toList();
    final isDesktop = MediaQuery.sizeOf(context).width >= 1100;
    final contentWidth = isDesktop ? double.infinity : 700.0;

    final filters = _categoryPaymentFilters(
      categories: categories,
      categoryValue: _categoryFilter,
      paymentValue: _paymentModeFilter,
      onCategoryChanged: (value) => setState(() {
        _categoryFilter = value;
        _selectedTransactions.clear();
      }),
      onPaymentChanged: (value) => setState(() {
        _paymentModeFilter = value;
        _selectedTransactions.clear();
      }),
    );
    final overview = <Widget>[
      _monthSelector(),
      const SizedBox(height: 12),
      _monthBalanceCard(income, expenses),
      const SizedBox(height: 12),
      _expenseStreakCard(),
      if (monthEntries.isNotEmpty) ...[const SizedBox(height: 12), filters],
    ];
    final recentTransactions = <Widget>[
      Row(
        children: [
          Expanded(
            child: isDesktop
                ? Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Recent transactions',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${visible.length} of ${monthEntries.length} this month',
                        style: Theme.of(
                          context,
                        ).textTheme.labelMedium?.copyWith(color: _muted),
                      ),
                    ],
                  )
                : Text(
                    'Recent transactions',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
          ),
          if (isDesktop && monthEntries.isNotEmpty)
            SizedBox(width: 370, child: filters),
          if (isDesktop) const SizedBox(width: 8),
          PopupMenuButton<bool>(
            tooltip: 'Export CSV',
            icon: const Icon(Icons.ios_share_outlined),
            onSelected: (year) => _exportCsv(wholeYear: year),
            itemBuilder: (context) => [
              PopupMenuItem(
                value: false,
                child: Text('Export ${_monthName(_month)}'),
              ),
              PopupMenuItem(value: true, child: Text('Export ${_month.year}')),
            ],
          ),
          if (isDesktop)
            SegmentedButton<bool>(
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              segments: const [
                ButtonSegment<bool>(
                  value: false,
                  icon: Icon(Icons.view_agenda_outlined),
                ),
                ButtonSegment<bool>(
                  value: true,
                  icon: Icon(Icons.table_chart_outlined),
                ),
              ],
              selected: {_sheetView},
              onSelectionChanged: (value) => setState(() {
                _sheetView = value.first;
                _selectedTransactions.clear();
              }),
            )
          else ...[
            Text(
              '${visible.length} of ${monthEntries.length}',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: _muted),
            ),
            IconButton.filledTonal(
              tooltip: _sheetView ? 'List view' : 'Sheet view',
              onPressed: () => setState(() {
                _sheetView = !_sheetView;
                _selectedTransactions.clear();
              }),
              icon: Icon(
                _sheetView
                    ? Icons.view_agenda_outlined
                    : Icons.table_chart_outlined,
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 10),
      if (_sheetView && selected.isNotEmpty) ...[
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                Text('${selected.length} selected'),
                const Spacer(),
                if (selected.length == 1)
                  TextButton.icon(
                    onPressed: () => _editSelectedTransaction(selected.single),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
                TextButton.icon(
                  onPressed: () => _deleteSelectedTransactions(selected),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
      if (visible.isEmpty && monthEntries.isEmpty)
        _emptyTransactions()
      else if (visible.isEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                const Expanded(
                  child: Text('No transactions match these filters.'),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _categoryFilter = null;
                    _paymentModeFilter = null;
                    _selectedTransactions.clear();
                  }),
                  child: const Text('Clear'),
                ),
              ],
            ),
          ),
        )
      else if (_sheetView)
        _transactionSheet(visible)
      else
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var index = 0; index < visible.length; index++) ...[
                _transactionRow(visible[index]),
                if (index != visible.length - 1)
                  const Divider(height: 1, indent: 78, endIndent: 16),
              ],
            ],
          ),
        ),
    ];

    final desktopTotals = <Widget>[
      Expanded(
        flex: 5,
        child: _desktopMetricCard(
          label: 'Net this month',
          amount: income - expenses,
          detail: 'Income minus expenses',
          emphasize: true,
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        flex: 13,
        child: _desktopMetricGroup(income: income, expenses: expenses),
      ),
    ];

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: contentWidth),
        child: isDesktop
            ? ListView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                children: [
                  Row(children: desktopTotals),
                  const SizedBox(height: 12),
                  _expenseStreakCard(),
                  const SizedBox(height: 18),
                  ...recentTransactions,
                  if (_store.syncConfigured) ...[
                    const SizedBox(height: 12),
                    _syncFooter(),
                  ],
                ],
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 110),
                children: [
                  ...overview,
                  const SizedBox(height: 22),
                  ...recentTransactions,
                ],
              ),
      ),
    );
  }

  Widget _monthSelector() {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _monthName(_month),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Your month, at a glance',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: _muted),
              ),
            ],
          ),
        ),
        IconButton.filledTonal(
          tooltip: 'Previous month',
          onPressed: () => _changeMonth(-1),
          icon: const Icon(Icons.chevron_left),
        ),
        const SizedBox(width: 5),
        IconButton.filledTonal(
          tooltip: 'Next month',
          onPressed: () => _changeMonth(1),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  Widget _categoryPaymentFilters({
    required List<String> categories,
    required String? categoryValue,
    required PaymentMethod? paymentValue,
    required ValueChanged<String?> onCategoryChanged,
    required ValueChanged<PaymentMethod?> onPaymentChanged,
    String categoryLabel = 'Category',
  }) {
    if (MediaQuery.sizeOf(context).width >= 1100) {
      final colors = Theme.of(context).colorScheme;
      Widget pill(String label, Widget menu) => Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            menu,
            IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Icon(Icons.keyboard_arrow_down, size: 17, color: _muted),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
      final isPersonFilter = categoryLabel != 'Category';
      final categoryMenu = PopupMenuButton<String>(
        tooltip: categoryLabel,
        initialValue: categoryValue ?? _allCategoryMenuValue,
        onSelected: (value) =>
            onCategoryChanged(value == _allCategoryMenuValue ? null : value),
        child: const SizedBox.expand(),
        itemBuilder: (context) => [
          PopupMenuItem<String>(
            value: _allCategoryMenuValue,
            child: Text(
              isPersonFilter ? 'All people / sources' : 'All categories',
            ),
          ),
          for (final category in categories)
            PopupMenuItem<String>(value: category, child: Text(category)),
        ],
      );
      final paymentMenu = PopupMenuButton<_PaymentFilterChoice>(
        tooltip: 'Payment mode',
        initialValue: switch (paymentValue) {
          null => _PaymentFilterChoice.all,
          PaymentMethod.cash => _PaymentFilterChoice.cash,
          PaymentMethod.online => _PaymentFilterChoice.online,
        },
        onSelected: (value) => onPaymentChanged(switch (value) {
          _PaymentFilterChoice.all => null,
          _PaymentFilterChoice.cash => PaymentMethod.cash,
          _PaymentFilterChoice.online => PaymentMethod.online,
        }),
        child: const SizedBox.expand(),
        itemBuilder: (context) => const [
          PopupMenuItem<_PaymentFilterChoice>(
            value: _PaymentFilterChoice.all,
            child: Text('All modes'),
          ),
          PopupMenuItem<_PaymentFilterChoice>(
            value: _PaymentFilterChoice.cash,
            child: Text('Cash'),
          ),
          PopupMenuItem<_PaymentFilterChoice>(
            value: _PaymentFilterChoice.online,
            child: Text('Online'),
          ),
        ],
      );
      return Row(
        children: [
          Expanded(
            child: pill(
              categoryValue ??
                  (isPersonFilter ? 'All people / sources' : 'All categories'),
              categoryMenu,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: pill(
              paymentValue?.name.toUpperCase() ?? 'All modes',
              paymentMenu,
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<String?>(
            initialValue: categoryValue,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: categoryLabel,
              prefixIcon: const Icon(Icons.category_outlined),
              isDense: true,
            ),
            items: [
              DropdownMenuItem<String?>(
                value: null,
                child: Text(
                  categoryLabel == 'Category'
                      ? 'All categories'
                      : 'All people / sources',
                ),
              ),
              for (final category in categories)
                DropdownMenuItem<String?>(
                  value: category,
                  child: Text(category, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: onCategoryChanged,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: DropdownButtonFormField<PaymentMethod?>(
            initialValue: paymentValue,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Payment mode',
              prefixIcon: Icon(Icons.payments_outlined),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem<PaymentMethod?>(
                value: null,
                child: Text('All modes'),
              ),
              DropdownMenuItem<PaymentMethod?>(
                value: PaymentMethod.cash,
                child: Text('Cash'),
              ),
              DropdownMenuItem<PaymentMethod?>(
                value: PaymentMethod.online,
                child: Text('Online'),
              ),
            ],
            onChanged: onPaymentChanged,
          ),
        ),
      ],
    );
  }

  Widget _monthBalanceCard(int income, int expenses) {
    final net = income - expenses;
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Monthly totals',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                _DateStamp(date: _month, period: true),
              ],
            ),
            const Divider(height: 22),
            _totalLine('Income', income, Icons.south_west_rounded),
            const SizedBox(height: 11),
            _totalLine('Spent', expenses, Icons.north_east_rounded),
            const Divider(height: 22),
            _totalLine('Net', net, Icons.account_balance_wallet_outlined),
            const Divider(height: 22),
            _totalLine(
              'Cash net this month',
              _paymentFlow(PaymentMethod.cash),
              Icons.payments_outlined,
            ),
            const SizedBox(height: 9),
            _totalLine(
              'Online net this month',
              _paymentFlow(PaymentMethod.online),
              Icons.account_balance_outlined,
            ),
          ],
        ),
      ),
    );
  }

  Widget _desktopMetricCard({
    required String label,
    required int amount,
    required String detail,
    bool emphasize = false,
    double height = 106,
  }) {
    final colors = Theme.of(context).colorScheme;
    return ShadCard(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 14),
      backgroundColor: emphasize ? colors.primary : colors.surface,
      radius: BorderRadius.circular(18),
      border: ShadBorder.all(
        color: emphasize ? colors.primary : colors.outlineVariant,
        width: emphasize ? 0 : 1,
      ),
      shadows: const [],
      child: emphasize
          ? Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned(
                  right: -30,
                  top: -34,
                  child: SizedBox(
                    width: 132,
                    height: 132,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        for (final diameter in [118.0, 88.0, 58.0])
                          Container(
                            width: diameter,
                            height: diameter,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.onPrimary.withValues(alpha: .16),
                              ),
                            ),
                          ),
                        Icon(
                          Icons.auto_awesome_outlined,
                          size: 20,
                          color: colors.onPrimary.withValues(alpha: .9),
                        ),
                      ],
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _desktopMetricContent(
                    label: label,
                    amount: amount,
                    detail: detail,
                    emphasize: true,
                  ),
                ),
              ],
            )
          : _desktopMetricContent(label: label, amount: amount, detail: detail),
    );
  }

  Widget _desktopMetricContent({
    required String label,
    required int amount,
    required String detail,
    bool emphasize = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: emphasize ? colors.onPrimary.withValues(alpha: .8) : _muted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          formatNpr(amount),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: emphasize ? colors.onPrimary : colors.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          detail,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: emphasize ? colors.onPrimary.withValues(alpha: .75) : _muted,
          ),
        ),
      ],
    );
  }

  Widget _desktopMetricGroup({required int income, required int expenses}) {
    return ShadCard(
      height: 106,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
      backgroundColor: Theme.of(context).colorScheme.surface,
      radius: BorderRadius.circular(18),
      border: ShadBorder.all(
        color: Theme.of(context).colorScheme.outlineVariant,
        width: 1,
      ),
      shadows: const [],
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: _desktopMetricContent(
              label: 'Income',
              amount: income,
              detail: 'This month',
            ),
          ),
          _metricDivider(),
          Expanded(
            flex: 4,
            child: _desktopMetricContent(
              label: 'Spent',
              amount: expenses,
              detail: 'This month',
            ),
          ),
          _metricDivider(),
          Expanded(flex: 5, child: _desktopPaymentContent()),
        ],
      ),
    );
  }

  Widget _metricDivider() => Container(
    height: 70,
    width: 1,
    margin: const EdgeInsets.symmetric(horizontal: 14),
    color: Theme.of(context).colorScheme.outlineVariant,
  );

  Widget _desktopPaymentContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          children: [
            Icon(
              Icons.account_balance_wallet_outlined,
              size: 15,
              color: _muted,
            ),
            const SizedBox(width: 6),
            Text(
              'Payment breakdown',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: _muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _compactPaymentLine('Cash net', _paymentFlow(PaymentMethod.cash)),
        const SizedBox(height: 5),
        _compactPaymentLine('Online net', _paymentFlow(PaymentMethod.online)),
      ],
    );
  }

  Widget _compactPaymentLine(String label, int amount) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: _muted),
        ),
      ),
      Text(
        formatNpr(amount),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );

  Widget _streakGoal(int current, int best, bool isDark) {
    final colors = Theme.of(context).colorScheme;
    final labelColor = isDark
        ? colors.onSurfaceVariant
        : const Color(0xFF79592F);
    return SizedBox(
      width: 110,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.flag_outlined, size: 13, color: labelColor),
              const SizedBox(width: 4),
              Text(
                '3-day goal',
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: (current / 3).clamp(0.0, 1.0),
            minHeight: 4,
            borderRadius: BorderRadius.circular(4),
            backgroundColor: isDark ? colors.surface : const Color(0xFFE9D3A9),
            color: isDark ? colors.primary : const Color(0xFFC6883E),
          ),
          const SizedBox(height: 3),
          Text(
            'Best: $best days',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: labelColor),
          ),
        ],
      ),
    );
  }

  Widget _expenseStreakCard() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayLogged = _expenseDays.contains(today);
    final current = _currentExpenseStreak(today);
    final best = _bestExpenseStreak(today);
    final streakColors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final week = List.generate(
      7,
      (index) => DateTime(today.year, today.month, today.day - 6 + index),
    );

    if (MediaQuery.sizeOf(context).width >= 1100) {
      return ShadCard(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        backgroundColor: isDark
            ? streakColors.surfaceContainerHighest
            : const Color(0xFFFFF3D9),
        radius: BorderRadius.circular(18),
        border: ShadBorder.all(
          color: isDark ? streakColors.outlineVariant : const Color(0xFFFFF3D9),
          width: 1,
        ),
        shadows: const [],
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: isDark
                    ? streakColors.surfaceContainerLow
                    : const Color(0xFFFFE5B5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.local_fire_department,
                color: isDark ? streakColors.tertiary : const Color(0xFF9C5B18),
                size: 19,
              ),
            ),
            const SizedBox(width: 11),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Expense streak · $current days',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                Text(
                  todayLogged
                      ? 'Today is logged · Best: $best days'
                      : 'Log an expense today to start your streak · Best: $best days',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: isDark
                        ? streakColors.onSurfaceVariant
                        : const Color(0xFF79592F),
                  ),
                ),
              ],
            ),
            const Spacer(),
            Text(
              'THIS WEEK',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: isDark
                    ? streakColors.onSurfaceVariant
                    : const Color(0xFF79592F),
                fontWeight: FontWeight.w700,
                letterSpacing: .3,
              ),
            ),
            const SizedBox(width: 10),
            for (final day in week)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 25,
                      height: 25,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _expenseDays.contains(day)
                            ? Theme.of(context).colorScheme.primary
                            : streakColors.surface.withValues(alpha: .9),
                      ),
                      child: Center(
                        child: _expenseDays.contains(day)
                            ? Icon(
                                Icons.check,
                                size: 15,
                                color: Theme.of(context).colorScheme.onPrimary,
                              )
                            : Text(
                                _weekdayShort(day)[0],
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(width: 14),
            _streakGoal(current, best, isDark),
          ],
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.local_fire_department, color: _vermilion),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Expense streak',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '$current day${current == 1 ? '' : 's'}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Best: $best day${best == 1 ? '' : 's'}',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: _muted),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                for (final day in week)
                  Expanded(
                    child: Column(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _expenseDays.contains(day)
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerHighest,
                          ),
                          child: _expenseDays.contains(day)
                              ? Icon(
                                  Icons.check,
                                  size: 17,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onPrimary,
                                )
                              : null,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _weekdayShort(day),
                          style: Theme.of(
                            context,
                          ).textTheme.labelSmall?.copyWith(color: _muted),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              todayLogged
                  ? 'Today is tracked. Keep your streak going tomorrow.'
                  : current > 0
                  ? 'Log today’s expenses to keep your streak going.'
                  : 'Add an expense today to start a streak.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  int _currentExpenseStreak(DateTime today) {
    var cursor = today;
    if (!_expenseDays.contains(cursor)) {
      cursor = DateTime(today.year, today.month, today.day - 1);
    }
    var streak = 0;
    while (_expenseDays.contains(cursor)) {
      streak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    return streak;
  }

  int _bestExpenseStreak(DateTime today) {
    final days = _expenseDays.where((day) => !day.isAfter(today)).toList()
      ..sort();
    var best = 0;
    var streak = 0;
    DateTime? previous;
    for (final day in days) {
      streak =
          previous != null &&
              day == DateTime(previous.year, previous.month, previous.day + 1)
          ? streak + 1
          : 1;
      if (streak > best) best = streak;
      previous = day;
    }
    return best;
  }

  int _paymentFlow(PaymentMethod method) => _transactions
      .where((t) => _inMonth(t.date, _month) && t.paymentMethod == method)
      .fold(
        0,
        (sum, t) =>
            sum +
            switch (t.kind) {
              TransactionKind.income ||
              TransactionKind.borrowed => t.amountMinor,
              TransactionKind.expense || TransactionKind.lent => -t.amountMinor,
            },
      );

  Widget _transactionSheet(List<FinanceTransaction> rows) {
    if (MediaQuery.sizeOf(context).width < 840) {
      return Column(
        children: [
          for (final transaction in rows) _mobileSheetRow(transaction),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => Card(
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: DataTable(
              showCheckboxColumn: true,
              headingRowHeight: 39,
              dataRowMinHeight: 34,
              dataRowMaxHeight: 42,
              horizontalMargin: 12,
              columnSpacing: 18,
              headingTextStyle: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(
                    color: _muted,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
              dataTextStyle: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(fontSize: 13),
              onSelectAll: (selected) => setState(() {
                if (selected == true) {
                  _selectedTransactions.addAll(rows.map((row) => row.id));
                } else {
                  _selectedTransactions.removeAll(rows.map((row) => row.id));
                }
              }),
              columns: const [
                DataColumn(label: Text('Date')),
                DataColumn(label: Text('Category')),
                DataColumn(label: Text('Type')),
                DataColumn(label: Text('Note')),
                DataColumn(label: Text('Method')),
                DataColumn(label: Text('Amount'), numeric: true),
                DataColumn(label: SizedBox(width: 24)),
              ],
              rows: [
                for (final t in rows)
                  DataRow(
                    selected: _selectedTransactions.contains(t.id),
                    cells: [
                      DataCell(
                        Text('${t.date.day} ${_monthShort(t.date)}'),
                        onTap: () => _openEntryForm(current: t),
                      ),
                      DataCell(
                        Text(t.category),
                        onTap: () => _openEntryForm(current: t),
                      ),
                      DataCell(
                        Text(_kindLabel(t.kind)),
                        onTap: () => _openEntryForm(current: t),
                      ),
                      DataCell(
                        Text(
                          t.note.isEmpty ? '—' : t.note,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => _openEntryForm(current: t),
                      ),
                      DataCell(
                        Text(t.paymentMethod.name.toUpperCase()),
                        onTap: () => _openEntryForm(current: t),
                      ),
                      DataCell(
                        Text(
                          '${t.kind == TransactionKind.income || t.kind == TransactionKind.lent ? '+' : '−'}${formatNpr(t.amountMinor)}',
                        ),
                        onTap: () => _openEntryForm(current: t),
                      ),
                      DataCell(
                        PopupMenuButton<String>(
                          tooltip: 'Transaction actions',
                          padding: EdgeInsets.zero,
                          iconSize: 17,
                          onSelected: (action) {
                            if (action == 'edit') {
                              _openEntryForm(current: t);
                            } else {
                              _removeTransaction(t);
                            }
                          },
                          itemBuilder: (context) => const [
                            PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('Delete'),
                            ),
                          ],
                        ),
                      ),
                    ],
                    onSelectChanged: (selected) {
                      if (selected != null) {
                        _setTransactionSelected(t.id, selected);
                      }
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _mobileSheetRow(FinanceTransaction transaction) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    clipBehavior: Clip.antiAlias,
    color: _selectedTransactions.contains(transaction.id)
        ? Theme.of(context).colorScheme.secondaryContainer.withValues(alpha: .6)
        : null,
    child: InkWell(
      onTap: () => _editSelectedTransaction(transaction),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Checkbox(
                  value: _selectedTransactions.contains(transaction.id),
                  onChanged: (selected) => _setTransactionSelected(
                    transaction.id,
                    selected ?? false,
                  ),
                ),
                _DateStamp(date: transaction.date),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    transaction.note.isEmpty
                        ? transaction.category
                        : transaction.note,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ),
                Text(
                  '${transaction.kind == TransactionKind.income || transaction.kind == TransactionKind.lent ? '+' : '−'}${formatNpr(transaction.amountMinor)}',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ],
            ),
            const Divider(height: 22),
            _mobileSheetField('Category', transaction.category),
            _mobileSheetField('Type', _kindLabel(transaction.kind)),
            if (transaction.note.isNotEmpty)
              _mobileSheetField('Note', transaction.note),
            _mobileSheetField(
              'Method',
              transaction.paymentMethod.name.toUpperCase(),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _mobileSheetField(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(
            color: _muted,
            letterSpacing: .5,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 15),
        ),
      ],
    ),
  );

  Widget _totalLine(String label, int amount, IconData icon) {
    final color = Theme.of(context).colorScheme.onPrimaryContainer;
    return Row(
      children: [
        Icon(icon, size: 18, color: color.withValues(alpha: .76)),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: color.withValues(alpha: .82),
            ),
          ),
        ),
        Text(
          formatNpr(amount),
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _transactionRow(FinanceTransaction transaction) {
    final color =
        transaction.kind == TransactionKind.income ||
            transaction.kind == TransactionKind.lent
        ? _evergreen
        : _ink;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(14, 5, 8, 5),
      leading: _DateStamp(date: transaction.date),
      title: Text(
        transaction.note.isEmpty ? transaction.category : transaction.note,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          fontSize: 15,
        ),
      ),
      subtitle: Text(
        transaction.note.isEmpty
            ? _kindLabel(transaction.kind)
            : transaction.category,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: _muted, fontSize: 13),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${transaction.kind == TransactionKind.income || transaction.kind == TransactionKind.lent ? '+' : '−'}${formatNpr(transaction.amountMinor)}',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: color,
              fontSize: 15,
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Transaction options',
            onSelected: (value) {
              if (value == 'edit') _openEntryForm(current: transaction);
              if (value == 'delete') _removeTransaction(transaction);
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _emptyTransactions() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 26, 22, 25),
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: _mist,
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(Icons.receipt_long_outlined, color: _evergreen),
            ),
            const SizedBox(height: 13),
            Text(
              'A fresh page',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 5),
            Text(
              'Add your first expense and it will appear here with its date, category, and amount.',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: _muted),
            ),
            const SizedBox(height: 15),
            FilledButton.icon(
              onPressed: _openEntryForm,
              icon: const Icon(Icons.add),
              label: const Text('Add an expense'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryPage() {
    final isDesktop = MediaQuery.sizeOf(context).width >= 1100;
    final monthEntries = _transactions.where(
      (transaction) => _inMonth(transaction.date, _month),
    );
    final expenses = monthEntries
        .where((entry) => entry.kind == TransactionKind.expense)
        .toList();
    final total = expenses.fold<int>(
      0,
      (sum, entry) => sum + entry.amountMinor,
    );
    final grouped = <String, int>{};
    for (final entry in expenses) {
      grouped.update(
        entry.category,
        (value) => value + entry.amountMinor,
        ifAbsent: () => entry.amountMinor,
      );
    }
    final sorted = grouped.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final dailyTotals = <DateTime, _DailyTotals>{};
    for (final transaction in monthEntries) {
      final date = DateTime(
        transaction.date.year,
        transaction.date.month,
        transaction.date.day,
      );
      final totals = dailyTotals.putIfAbsent(date, () => _DailyTotals(date));
      if (transaction.kind == TransactionKind.expense) {
        totals.expense += transaction.amountMinor;
      } else if (transaction.kind == TransactionKind.income) {
        totals.income += transaction.amountMinor;
      } else if (transaction.kind == TransactionKind.lent) {
        totals.lent += transaction.amountMinor;
      } else {
        totals.borrowed += transaction.amountMinor;
      }
    }
    final chronologicalDays = dailyTotals.values.toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    var runningBalance = _store.monthlyOpeningBalanceMinor;
    for (final day in chronologicalDays) {
      day.startingMoney = runningBalance;
      runningBalance += day.income + day.borrowed - day.expense - day.lent;
      day.endingMoney = runningBalance;
    }
    final daily = chronologicalDays.reversed.toList();
    final spentCard = isDesktop
        ? _desktopMetricCard(
            label: 'Spent this month',
            amount: total,
            detail:
                '${expenses.length} expense${expenses.length == 1 ? '' : 's'} recorded',
            emphasize: true,
            height: 136,
          )
        : Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Spent this month',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      _DateStamp(date: _month, period: true),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    formatNpr(total),
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '${expenses.length} expense${expenses.length == 1 ? '' : 's'} recorded',
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(color: _muted),
                  ),
                ],
              ),
            ),
          );
    final categorySection = Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'By category',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            if (sorted.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Category totals will show here after you add expenses.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: _muted),
                ),
              )
            else
              for (var index = 0; index < sorted.length; index++) ...[
                _CategoryTotal(
                  category: sorted[index].key,
                  amount: sorted[index].value,
                  total: total,
                ),
                if (index < sorted.length - 1)
                  SizedBox(height: isDesktop ? 13 : 19),
              ],
          ],
        ),
      ),
    );
    final dailySection = isDesktop
        ? Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: _dailyNetSection(daily),
            ),
          )
        : _dailyNetSection(daily);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isDesktop ? double.infinity : 850,
        ),
        child: isDesktop
            ? ListView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                children: [
                  Row(
                    children: [
                      Expanded(child: spentCard),
                      const SizedBox(width: 12),
                      Expanded(child: _budgetCard(total)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  categorySection,
                  const SizedBox(height: 16),
                  dailySection,
                ],
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  _monthSelector(),
                  const SizedBox(height: 14),
                  spentCard,
                  const SizedBox(height: 12),
                  _budgetCard(total),
                  const SizedBox(height: 22),
                  categorySection,
                  const SizedBox(height: 22),
                  dailySection,
                ],
              ),
      ),
    );
  }

  Widget _dailyNetSection(List<_DailyTotals> days) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final isDesktop = MediaQuery.sizeOf(context).width >= 1100;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isDesktop)
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Daily expense & net',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Net expense = expenses minus income for that day.',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: _muted),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: _editOpeningBalance,
                icon: const Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 17,
                ),
                label: Text(
                  _store.monthlyOpeningBalanceMinor == 0
                      ? 'Set starting money'
                      : 'Starting money · ${formatNpr(_store.monthlyOpeningBalanceMinor)}',
                ),
              ),
            ],
          )
        else ...[
          Text(
            'Daily expense & net',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'Net expense = expenses minus income for that day.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: _muted),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _editOpeningBalance,
              icon: const Icon(Icons.account_balance_wallet_outlined),
              label: Text(
                _store.monthlyOpeningBalanceMinor == 0
                    ? 'Set starting money'
                    : 'Starting money · ${formatNpr(_store.monthlyOpeningBalanceMinor)}',
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        if (days.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                'Daily totals will appear after you add income or expenses.',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: _muted),
              ),
            ),
          )
        else if (wide)
          Card(
            clipBehavior: Clip.antiAlias,
            color: isDesktop ? Colors.transparent : null,
            shape: isDesktop
                ? RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide.none,
                  )
                : null,
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: DataTable(
                    headingRowHeight: 36,
                    dataRowMinHeight: 36,
                    dataRowMaxHeight: 44,
                    horizontalMargin: 14,
                    columnSpacing: 20,
                    headingRowColor: WidgetStatePropertyAll(
                      Theme.of(context).colorScheme.surfaceContainerLow,
                    ),
                    headingTextStyle: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: _muted, fontWeight: FontWeight.w700),
                    dataTextStyle: Theme.of(context).textTheme.bodySmall,
                    columns: const [
                      DataColumn(label: Text('Date')),
                      DataColumn(label: Text('Starting'), numeric: true),
                      DataColumn(label: Text('Income'), numeric: true),
                      DataColumn(label: Text('Expense'), numeric: true),
                      DataColumn(label: Text('Lent'), numeric: true),
                      DataColumn(label: Text('Borrowed'), numeric: true),
                      DataColumn(label: Text('Net expense'), numeric: true),
                      DataColumn(label: Text('Ending'), numeric: true),
                    ],
                    rows: [
                      for (final day in days)
                        DataRow(
                          cells: [
                            DataCell(
                              Text('${day.date.day} ${_monthShort(day.date)}'),
                            ),
                            DataCell(Text(formatNpr(day.startingMoney))),
                            DataCell(Text(formatNpr(day.income))),
                            DataCell(Text(formatNpr(day.expense))),
                            DataCell(Text(formatNpr(day.lent))),
                            DataCell(Text(formatNpr(day.borrowed))),
                            DataCell(
                              Text(
                                formatNpr(day.expense - day.income),
                                style: TextStyle(
                                  color: day.expense >= day.income
                                      ? _vermilion
                                      : _evergreen,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            DataCell(
                              Text(
                                formatNpr(day.endingMoney),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          Column(
            children: [
              for (final day in days)
                Card(
                  margin: const EdgeInsets.only(bottom: 9),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${day.date.day} ${_monthShort(day.date)}',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 12),
                        _dailyMetric('Starting money', day.startingMoney),
                        const SizedBox(height: 8),
                        _dailyMetric('Income', day.income),
                        const SizedBox(height: 8),
                        _dailyMetric('Expense', day.expense),
                        if (day.lent > 0) ...[
                          const SizedBox(height: 8),
                          _dailyMetric('Lent', day.lent),
                        ],
                        if (day.borrowed > 0) ...[
                          const SizedBox(height: 8),
                          _dailyMetric('Borrowed', day.borrowed),
                        ],
                        const Divider(height: 18),
                        _dailyMetric(
                          'Net expense',
                          day.expense - day.income,
                          emphasized: true,
                        ),
                        const SizedBox(height: 8),
                        _dailyMetric(
                          'Ending money',
                          day.endingMoney,
                          emphasized: true,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _dailyMetric(String label, int amount, {bool emphasized = false}) =>
      Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: _muted)),
          ),
          Text(
            formatNpr(amount),
            style: TextStyle(
              fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
              color: emphasized
                  ? (amount >= 0 ? _vermilion : _evergreen)
                  : null,
            ),
          ),
        ],
      );

  Widget _budgetCard(int spent) {
    final budget = _store.monthlyBudgetMinor;
    final remaining = budget - spent;
    final progress = budget <= 0 ? 0.0 : (spent / budget).clamp(0.0, 1.0);
    if (MediaQuery.sizeOf(context).width >= 1100) {
      return Card(
        child: SizedBox(
          height: 136,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Monthly budget',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          TextButton(
                            onPressed: _editBudget,
                            child: Text(budget == 0 ? 'Set budget' : 'Edit'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        budget == 0
                            ? 'Set a spending limit for ${_monthName(_month)}.'
                            : '${formatNpr(spent)} of ${formatNpr(budget)}',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        budget == 0
                            ? 'Track how much of your budget is used.'
                            : remaining >= 0
                            ? '${formatNpr(remaining)} remaining'
                            : '${formatNpr(-remaining)} over budget',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: remaining < 0 ? _vermilion : _muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                SizedBox(
                  width: 64,
                  height: 64,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 5,
                          backgroundColor: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                          color: remaining < 0 ? _vermilion : _evergreen,
                          strokeCap: StrokeCap.round,
                        ),
                      ),
                      Text(
                        budget == 0
                            ? '—'
                            : '${(spent / budget * 100).round()}%',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: remaining < 0 ? _vermilion : _evergreen,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Monthly budget',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _editBudget,
                  child: Text(budget == 0 ? 'Set budget' : 'Edit'),
                ),
              ],
            ),
            if (budget == 0)
              Text(
                'Set a spending limit for ${_monthName(_month)}.',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: _muted),
              )
            else ...[
              Text(
                '${formatNpr(spent)} of ${formatNpr(budget)}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 9,
                  color: remaining < 0 ? _vermilion : _evergreen,
                  backgroundColor: _mist,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                remaining >= 0
                    ? '${formatNpr(remaining)} remaining'
                    : '${formatNpr(-remaining)} over budget',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: remaining < 0 ? _vermilion : _muted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _editBudget() async {
    final controller = TextEditingController(
      text: _store.monthlyBudgetMinor == 0
          ? ''
          : (_store.monthlyBudgetMinor / 100).toStringAsFixed(2),
    );
    final amount = await showDialog<int?>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Monthly spending budget'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            prefixText: 'Rs  ',
            hintText: '0.00',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 0),
            child: const Text('Clear'),
          ),
          FilledButton(
            onPressed: () {
              final n = double.tryParse(controller.text.trim());
              if (n != null && n >= 0) {
                Navigator.pop(context, (n * 100).round());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (amount == null) return;
    await _store.setMonthlyBudget(amount, month: _month);
    if (mounted) setState(() {});
  }

  Future<void> _editOpeningBalance() async {
    final controller = TextEditingController(
      text: (_store.monthlyOpeningBalanceMinor / 100).toStringAsFixed(2),
    );
    final amount = await showDialog<int?>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${_monthName(_month)} starting money'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            prefixText: 'Rs  ',
            hintText: '0.00',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = double.tryParse(controller.text.trim());
              if (value != null && value >= 0) {
                Navigator.pop(context, (value * 100).round());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (amount == null) return;
    await _store.setMonthlyOpeningBalance(amount, month: _month);
    if (mounted) setState(() {});
  }

  Widget _creditsPage() {
    final isDesktop = MediaQuery.sizeOf(context).width >= 1100;
    final monthCredits = _transactions
        .where(
          (t) =>
              _inMonth(t.date, _month) &&
              (t.kind == TransactionKind.lent ||
                  t.kind == TransactionKind.borrowed),
        )
        .toList();
    final creditCategories =
        monthCredits.map((transaction) => transaction.category).toSet().toList()
          ..sort();
    final credits = monthCredits.where((transaction) {
      if (_creditCategoryFilter != null &&
          transaction.category != _creditCategoryFilter) {
        return false;
      }
      return _creditPaymentModeFilter == null ||
          transaction.paymentMethod == _creditPaymentModeFilter;
    }).toList();
    final lent = credits
        .where((t) => t.kind == TransactionKind.lent)
        .fold<int>(0, (sum, t) => sum + t.amountMinor);
    final borrowed = credits
        .where((t) => t.kind == TransactionKind.borrowed)
        .fold<int>(0, (sum, t) => sum + t.amountMinor);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isDesktop ? 1480 : 850),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            isDesktop ? 24 : 20,
            isDesktop ? 8 : 18,
            isDesktop ? 24 : 20,
            32,
          ),
          children: [
            if (!isDesktop) ...[_monthSelector(), const SizedBox(height: 14)],
            if (!isDesktop) ...[
              _categoryPaymentFilters(
                categories: creditCategories,
                categoryValue: _creditCategoryFilter,
                paymentValue: _creditPaymentModeFilter,
                categoryLabel: 'Person / source',
                onCategoryChanged: (value) =>
                    setState(() => _creditCategoryFilter = value),
                onPaymentChanged: (value) =>
                    setState(() => _creditPaymentModeFilter = value),
              ),
              const SizedBox(height: 12),
            ],
            if (isDesktop)
              Row(
                children: [
                  Expanded(
                    child: _desktopMetricCard(
                      label: 'Net owed to you',
                      amount: lent - borrowed,
                      detail: 'Lent minus borrowed',
                      emphasize: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _desktopMetricCard(
                      label: 'You lent',
                      amount: lent,
                      detail: 'This month',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _desktopMetricCard(
                      label: 'You borrowed',
                      amount: borrowed,
                      detail: 'This month',
                    ),
                  ),
                ],
              )
            else
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Credits this month',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 16),
                      _totalLine('You lent', lent, Icons.call_made),
                      const SizedBox(height: 10),
                      _totalLine('You borrowed', borrowed, Icons.call_received),
                      const Divider(height: 22),
                      _totalLine(
                        'Net owed to you',
                        lent - borrowed,
                        Icons.credit_score,
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Credit records',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (isDesktop && creditCategories.isNotEmpty)
                  SizedBox(
                    width: 370,
                    child: _categoryPaymentFilters(
                      categories: creditCategories,
                      categoryValue: _creditCategoryFilter,
                      paymentValue: _creditPaymentModeFilter,
                      categoryLabel: 'Person / source',
                      onCategoryChanged: (value) =>
                          setState(() => _creditCategoryFilter = value),
                      onPaymentChanged: (value) =>
                          setState(() => _creditPaymentModeFilter = value),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (credits.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    monthCredits.isEmpty
                        ? 'Record money you lend or borrow using Add credit record.'
                        : 'No credit records match these filters.',
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(color: _muted),
                  ),
                ),
              )
            else
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < credits.length; i++) ...[
                      _transactionRow(credits[i]),
                      if (i != credits.length - 1)
                        const Divider(height: 1, indent: 78),
                    ],
                  ],
                ),
              ),
            if (!isDesktop) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () =>
                    _openEntryForm(initialKind: TransactionKind.lent),
                icon: const Icon(Icons.add),
                label: const Text('Add credit record'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    _appThemeMode.value = mode;
    await _store.setThemeMode(mode);
  }

  Future<void> _chooseAccentColor() async {
    final current = HSVColor.fromColor(_appAccentColor.value);
    var hue = current.hue;
    var saturation = current.saturation;
    var brightness = current.value;
    final hexController = TextEditingController(
      text:
          '#${_appAccentColor.value.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
    );
    Future<void>? dialogRemoved;
    final selected = await showDialog<Color>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, updateDialog) {
          dialogRemoved ??= ModalRoute.of(context)?.completed;
          final preview = HSVColor.fromAHSV(
            1,
            hue,
            saturation,
            brightness,
          ).toColor();
          final presets = <(String, Color)>[
            ('Forest', const Color(0xFF205B48)),
            ('Ocean', const Color(0xFF376A91)),
            ('Iris', const Color(0xFF79539A)),
            ('Clay', const Color(0xFFAA5546)),
            ('Ochre', const Color(0xFF94621F)),
            ('Slate', const Color(0xFF526176)),
          ];
          return Dialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width >= 1100 ? 480 : 360,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Accent color',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ],
                    ),
                    Text(
                      'Choose the color for buttons, highlights, and charts.',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: _muted),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Presets',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final preset in presets)
                          _AccentPreset(
                            label: preset.$1,
                            color: preset.$2,
                            selected:
                                preview.toARGB32() == preset.$2.toARGB32(),
                            onTap: () => updateDialog(() {
                              final hsv = HSVColor.fromColor(preset.$2);
                              hue = hsv.hue;
                              saturation = hsv.saturation;
                              brightness = hsv.value;
                              hexController.text =
                                  '#${preset.$2.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Custom color',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          'Hue, saturation & brightness',
                          style: Theme.of(
                            context,
                          ).textTheme.labelSmall?.copyWith(color: _muted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    _SaturationValuePicker(
                      hue: hue,
                      saturation: saturation,
                      brightness: brightness,
                      onChanged: (s, v) => updateDialog(() {
                        saturation = s;
                        brightness = v;
                        final color = HSVColor.fromAHSV(
                          1,
                          hue,
                          saturation,
                          brightness,
                        ).toColor();
                        hexController.text =
                            '#${color.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
                      }),
                    ),
                    const SizedBox(height: 8),
                    _HueStrip(
                      hue: hue,
                      onChanged: (value) => updateDialog(() {
                        hue = value;
                        final color = HSVColor.fromAHSV(
                          1,
                          hue,
                          saturation,
                          brightness,
                        ).toColor();
                        hexController.text =
                            '#${color.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
                      }),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        SizedBox(
                          width: 105,
                          child: Text(
                            'Hex value',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          'Preview',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        SizedBox(
                          width: 105,
                          height: 38,
                          child: TextField(
                            controller: hexController,
                            textAlignVertical: TextAlignVertical.center,
                            style: Theme.of(context).textTheme.bodySmall,
                            decoration: InputDecoration(
                              prefixIcon: Icon(
                                Icons.circle,
                                color: preview,
                                size: 13,
                              ),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onChanged: (raw) {
                              final value = raw.replaceAll('#', '');
                              if (value.length != 6) return;
                              final parsed = int.tryParse(value, radix: 16);
                              if (parsed == null) return;
                              updateDialog(() {
                                final hsv = HSVColor.fromColor(
                                  Color(0xFF000000 | parsed),
                                );
                                hue = hsv.hue;
                                saturation = hsv.saturation;
                                brightness = hsv.value;
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                FilledButton(
                                  onPressed: () {},
                                  style: FilledButton.styleFrom(
                                    backgroundColor: preview,
                                    minimumSize: const Size(0, 27),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                    ),
                                  ),
                                  child: const Text(
                                    'Add expense',
                                    style: TextStyle(fontSize: 10),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Selected',
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(color: preview),
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(5),
                                    child: LinearProgressIndicator(
                                      value: .64,
                                      minHeight: 4,
                                      color: preview,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Divider(height: 1),
                    const SizedBox(height: 9),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, preview),
                          child: const Text('Apply color'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    // showDialog completes when pop starts; keep the controller alive until the
    // closing transition has removed the TextField from the widget tree.
    await dialogRemoved;
    hexController.dispose();
    if (selected == null) return;
    _appAccentColor.value = selected;
    await _store.setAccentColor(selected.toARGB32());
  }

  Future<void> _addExpenseCategory() async {
    final controller = TextEditingController();
    final category = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New expense category'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Category name'),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (category == null || category.trim().isEmpty) return;
    if (_store.expenseCategories.any(
      (item) => item.toLowerCase() == category.toLowerCase(),
    )) {
      _showMessage('That category already exists.');
      return;
    }
    await _store.addExpenseCategory(category);
    if (mounted) setState(() {});
  }

  Widget _settingsPage() {
    final configured = _store.syncConfigured;
    final isDesktop = MediaQuery.sizeOf(context).width >= 1100;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isDesktop ? 1380 : 800),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
          children: [
            if (!isDesktop)
              Text(
                'Settings',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            const SizedBox(height: 4),
            Text(
              'Your data stays on your devices.',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: _muted),
            ),
            const SizedBox(height: 18),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Appearance',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<ThemeMode>(
                      segments: const [
                        ButtonSegment(
                          value: ThemeMode.system,
                          label: Text('System'),
                        ),
                        ButtonSegment(
                          value: ThemeMode.light,
                          label: Text('Light'),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          label: Text('Dark'),
                        ),
                      ],
                      selected: {_appThemeMode.value},
                      onSelectionChanged: (modes) => _setThemeMode(modes.first),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Accent color',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        CircleAvatar(
                          radius: 11,
                          backgroundColor: _appAccentColor.value,
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _chooseAccentColor,
                          child: const Text('Customize'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Daily expense reminder',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      Platform.isAndroid
                          ? 'Get a notification each day to log your expenses and protect your streak.'
                          : 'Reminders appear while FinTrack is open on this device.',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: _muted),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Reminder'),
                      subtitle: Text(
                        _store.dailyReminderEnabled ? 'On' : 'Off',
                      ),
                      value: _store.dailyReminderEnabled,
                      onChanged: _setDailyReminder,
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.schedule_outlined),
                      title: const Text('Reminder time'),
                      subtitle: Text(
                        TimeOfDay(
                          hour: _store.dailyReminderHour,
                          minute: _store.dailyReminderMinute,
                        ).format(context),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _chooseDailyReminderTime,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Expense categories',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton.filledTonal(
                          onPressed: _addExpenseCategory,
                          tooltip: 'Add expense category',
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final category in _store.expenseCategories)
                          Chip(label: Text(category)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 43,
                          height: 43,
                          decoration: BoxDecoration(
                            color: configured ? _mist : const Color(0xFFF1EEE5),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(
                            configured
                                ? Icons.sync
                                : Icons.phonelink_lock_outlined,
                            color: configured ? _evergreen : _muted,
                          ),
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Free device sync',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                configured
                                    ? 'Syncthing folder selected'
                                    : 'Optional · no account required',
                                style: Theme.of(
                                  context,
                                ).textTheme.bodySmall?.copyWith(color: _muted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 15),
                    Text(
                      configured
                          ? 'FinTrack keeps one transaction.jsonl file in a FinTrack folder inside this location. Syncthing can share it with your other devices; this app does not use a paid cloud service.'
                          : 'Install Syncthing on your devices and share a folder between them. Choose that folder here and FinTrack will create its own FinTrack folder inside it. Your tracker works locally before sync is set up.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        height: 1.45,
                        color: _muted,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (configured)
                      OutlinedButton.icon(
                        onPressed: _syncing
                            ? null
                            : () => _reload(showStatus: true),
                        icon: _syncing
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.sync),
                        label: const Text('Refresh shared folder'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: _configureSync,
                        icon: const Icon(Icons.folder_open_outlined),
                        label: const Text('Choose Syncthing folder'),
                      ),
                    if (configured) ...[
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: _configureSync,
                        icon: const Icon(Icons.drive_folder_upload_outlined),
                        label: const Text('Change folder'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.lock_outline, color: _evergreen),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Private by design',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Transactions are stored in app storage and in one readable transaction.jsonl file in the folder you choose. Protect that folder with your device account and Syncthing settings.',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(height: 1.45, color: _muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _syncFooter() => Row(
    children: [
      Icon(
        _syncHadError ? Icons.cloud_off_outlined : Icons.folder_shared_outlined,
        size: 17,
        color: _syncHadError ? _vermilion : _muted,
      ),
      const SizedBox(width: 7),
      Expanded(
        child: Text(
          _syncHadError
              ? 'Shared folder unavailable · local data is safe'
              : 'Syncthing shared folder · ${_syncing ? 'refreshing' : 'ready'}',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: _muted),
        ),
      ),
    ],
  );
}

class TransactionForm extends StatefulWidget {
  const TransactionForm({
    super.key,
    this.existing,
    required this.idFactory,
    required this.expenseCategories,
    required this.noteSuggestions,
    this.initialKind = TransactionKind.expense,
  });

  final FinanceTransaction? existing;
  final String Function() idFactory;
  final List<String> expenseCategories;
  final List<String> noteSuggestions;
  final TransactionKind initialKind;

  @override
  State<TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends State<TransactionForm> {
  late final TextEditingController _amountController;
  late final TextEditingController _noteController;
  late final TextEditingController _contactController;
  late TransactionKind _kind;
  late PaymentMethod _paymentMethod;
  late DateTime _date;
  String _category = 'Food';
  String? _error;

  static const _incomeCategories = ['Salary', 'Freelance', 'Gift', 'Other'];

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _amountController = TextEditingController(
      text: existing == null
          ? ''
          : (existing.amountMinor / 100).toStringAsFixed(2),
    );
    _noteController = TextEditingController(text: existing?.note ?? '');
    _contactController = TextEditingController(text: existing?.category ?? '');
    _kind = existing?.kind ?? widget.initialKind;
    _paymentMethod = existing?.paymentMethod ?? PaymentMethod.cash;
    _date = existing?.date ?? DateTime.now();
    _category = existing?.category ?? 'Food';
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    _contactController.dispose();
    super.dispose();
  }

  List<String> get _categories => _kind == TransactionKind.expense
      ? widget.expenseCategories
      : _incomeCategories;

  @override
  Widget build(BuildContext context) {
    final isCredit =
        _kind == TransactionKind.lent || _kind == TransactionKind.borrowed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.existing == null ? 'Add transaction' : 'Edit transaction',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<TransactionKind>(
                segments: const [
                  ButtonSegment(
                    value: TransactionKind.expense,
                    label: Text('Spend'),
                    icon: Icon(Icons.north_east),
                  ),
                  ButtonSegment(
                    value: TransactionKind.income,
                    label: Text('Earn'),
                    icon: Icon(Icons.south_west),
                  ),
                  ButtonSegment(
                    value: TransactionKind.lent,
                    label: Text('Lent'),
                    icon: Icon(Icons.call_made),
                  ),
                  ButtonSegment(
                    value: TransactionKind.borrowed,
                    label: Text('Borrowed'),
                    icon: Icon(Icons.call_received),
                  ),
                ],
                selected: {_kind},
                onSelectionChanged: (selection) => setState(() {
                  _kind = selection.first;
                  if (!_categories.contains(_category) &&
                      !(_kind == TransactionKind.lent ||
                          _kind == TransactionKind.borrowed)) {
                    _category = _categories.first;
                  }
                }),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _amountController,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(
                  RegExp(r'^\d{0,10}(\.\d{0,2})?$'),
                ),
              ],
              decoration: const InputDecoration(
                labelText: 'Amount',
                prefixText: 'Rs  ',
                hintText: '0.00',
              ),
            ),
            const SizedBox(height: 12),
            if (isCredit)
              TextField(
                controller: _contactController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Person or source',
                  hintText: 'Who is this with?',
                ),
              )
            else
              DropdownButtonFormField<String>(
                initialValue: _categories.contains(_category)
                    ? _category
                    : _categories.first,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final category in _categories)
                    DropdownMenuItem(value: category, child: Text(category)),
                ],
                onChanged: (value) =>
                    setState(() => _category = value ?? _categories.first),
              ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Payment method',
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            const SizedBox(height: 6),
            SegmentedButton<PaymentMethod>(
              segments: const [
                ButtonSegment(
                  value: PaymentMethod.cash,
                  label: Text('Cash'),
                  icon: Icon(Icons.payments_outlined),
                ),
                ButtonSegment(
                  value: PaymentMethod.online,
                  label: Text('Online'),
                  icon: Icon(Icons.account_balance_outlined),
                ),
              ],
              selected: {_paymentMethod},
              onSelectionChanged: (selection) =>
                  setState(() => _paymentMethod = selection.first),
            ),
            const SizedBox(height: 12),
            Autocomplete<String>(
              initialValue: TextEditingValue(text: _noteController.text),
              optionsBuilder: (value) {
                final query = value.text.trim().toLowerCase();
                return widget.noteSuggestions.where(
                  (note) => query.isEmpty || note.toLowerCase().contains(query),
                );
              },
              onSelected: (note) => _noteController.text = note,
              fieldViewBuilder:
                  (context, controller, focusNode, onFieldSubmitted) =>
                      TextField(
                        controller: controller,
                        focusNode: focusNode,
                        maxLength: 60,
                        textCapitalization: TextCapitalization.sentences,
                        onChanged: (value) => _noteController.text = value,
                        onSubmitted: (_) => onFieldSubmitted(),
                        decoration: const InputDecoration(
                          labelText: 'Note',
                          hintText: 'Optional · e.g. Lunch with Maya',
                          counterText: '',
                        ),
                      ),
              optionsViewBuilder: (context, onSelected, options) => Align(
                alignment: Alignment.topLeft,
                child: Material(
                  elevation: 5,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxHeight: 190,
                      maxWidth: 420,
                    ),
                    child: ListView.builder(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      itemCount: options.length,
                      itemBuilder: (context, index) {
                        final note = options.elementAt(index);
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.history_rounded, size: 18),
                          title: Text(
                            note,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => onSelected(note),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event_outlined),
              label: Text('${_date.day} ${_monthShort(_date)} ${_date.year}'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _save,
              child: Text(
                widget.existing == null ? 'Save transaction' : 'Save changes',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date != null) setState(() => _date = date);
  }

  void _save() {
    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter an amount greater than zero.');
      return;
    }
    final now = DateTime.now();
    Navigator.pop(
      context,
      FinanceTransaction(
        id: widget.existing?.id ?? widget.idFactory(),
        date: DateTime(_date.year, _date.month, _date.day),
        amountMinor: (amount * 100).round(),
        kind: _kind,
        category:
            (_kind == TransactionKind.lent || _kind == TransactionKind.borrowed)
            ? (_contactController.text.trim().isEmpty
                  ? 'Unknown'
                  : _contactController.text.trim())
            : _category,
        note: _noteController.text.trim(),
        updatedAt: now,
        paymentMethod: _paymentMethod,
      ),
    );
  }
}

class _DesktopNavItem extends StatelessWidget {
  const _DesktopNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? colors.secondaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            children: [
              Icon(
                selected ? selectedIcon : icon,
                size: 18,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 9),
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: selected ? colors.primary : colors.onSurface,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateStamp extends StatelessWidget {
  const _DateStamp({required this.date, this.period = false});

  final DateTime date;
  final bool period;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Container(
      width: period ? 74 : 48,
      height: period ? 34 : 49,
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 5),
      decoration: BoxDecoration(
        color: period ? Colors.white.withValues(alpha: .58) : _mist,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: color.withValues(alpha: .18)),
      ),
      child: period
          ? Center(
              child: Text(
                '${_monthShort(date).toUpperCase()}  ${date.year}',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                  letterSpacing: .4,
                ),
              ),
            )
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  date.day.toString().padLeft(2, '0'),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                    height: 1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _monthShort(date).toUpperCase(),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color.withValues(alpha: .76),
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .5,
                    height: 1,
                  ),
                ),
              ],
            ),
    );
  }
}

class _DailyTotals {
  _DailyTotals(this.date);

  final DateTime date;
  int income = 0;
  int expense = 0;
  int lent = 0;
  int borrowed = 0;
  int startingMoney = 0;
  int endingMoney = 0;
}

class _AccentPreset extends StatelessWidget {
  const _AccentPreset({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: SizedBox(
      width: 43,
      child: Column(
        children: [
          Container(
            width: 25,
            height: 25,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: selected ? Border.all(color: color, width: 2) : null,
            ),
            child: selected
                ? const Icon(Icons.check, size: 15, color: Colors.white)
                : null,
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(fontSize: 9),
          ),
        ],
      ),
    ),
  );
}

class _SaturationValuePicker extends StatelessWidget {
  const _SaturationValuePicker({
    required this.hue,
    required this.saturation,
    required this.brightness,
    required this.onChanged,
  });

  final double hue;
  final double saturation;
  final double brightness;
  final void Function(double saturation, double brightness) onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      void update(Offset point) => onChanged(
        (point.dx / constraints.maxWidth).clamp(0.0, 1.0),
        (1 - point.dy / 66).clamp(0.0, 1.0),
      );
      return GestureDetector(
        onTapDown: (event) => update(event.localPosition),
        onPanUpdate: (event) => update(event.localPosition),
        child: SizedBox(
          height: 66,
          width: double.infinity,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(
                    color: HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
                  ),
                ),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.white, Colors.transparent],
                      ),
                    ),
                  ),
                ),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: (constraints.maxWidth * saturation).clamp(
                    0.0,
                    constraints.maxWidth - 14,
                  ),
                  top: ((1 - brightness) * 66).clamp(0.0, 52),
                  child: IgnorePointer(
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.transparent,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: const [
                          BoxShadow(color: Colors.black38, blurRadius: 2),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _HueStrip extends StatelessWidget {
  const _HueStrip({required this.hue, required this.onChanged});

  final double hue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      void update(Offset point) =>
          onChanged((point.dx / constraints.maxWidth * 360).clamp(0.0, 360.0));
      return GestureDetector(
        onTapDown: (event) => update(event.localPosition),
        onPanUpdate: (event) => update(event.localPosition),
        child: SizedBox(
          height: 14,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Positioned.fill(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0xFFFF0000),
                          Color(0xFFFFFF00),
                          Color(0xFF00FF00),
                          Color(0xFF00FFFF),
                          Color(0xFF0000FF),
                          Color(0xFFFF00FF),
                          Color(0xFFFF0000),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: (constraints.maxWidth * hue / 360 - 5).clamp(
                  0.0,
                  constraints.maxWidth - 10,
                ),
                child: IgnorePointer(
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF205B48),
                      border: Border.all(color: Colors.white, width: 1.5),
                      boxShadow: const [
                        BoxShadow(color: Colors.black26, blurRadius: 2),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _CategoryTotal extends StatelessWidget {
  const _CategoryTotal({
    required this.category,
    required this.amount,
    required this.total,
  });

  final String category;
  final int amount;
  final int total;

  @override
  Widget build(BuildContext context) {
    final share = total == 0 ? 0.0 : (amount / total).clamp(0.0, 1.0);
    if (MediaQuery.sizeOf(context).width >= 1100) {
      return Row(
        children: [
          SizedBox(
            width: 112,
            child: Text(
              category,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: share,
                minHeight: 6,
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest,
                color: _evergreen,
              ),
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(
              '${(share * 100).round()}%',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: _muted),
            ),
          ),
          SizedBox(
            width: 124,
            child: Text(
              formatNpr(amount),
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                category,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              formatNpr(amount),
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: share,
            minHeight: 7,
            backgroundColor: _mist,
            color: category == 'Other' ? _vermilion : _evergreen,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          '${(share * 100).round()}% of spending',
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: _muted),
        ),
      ],
    );
  }
}

int _total(Iterable<FinanceTransaction> transactions, TransactionKind kind) =>
    transactions
        .where((entry) => entry.kind == kind)
        .fold(0, (sum, entry) => sum + entry.amountMinor);

bool _inMonth(DateTime date, DateTime month) =>
    date.year == month.year && date.month == month.month;

String _monthName(DateTime date) => '${_monthShort(date)} ${date.year}';

String _localDayKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _weekdayShort(DateTime date) =>
    const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][date.weekday - 1];

String _kindLabel(TransactionKind kind) => switch (kind) {
  TransactionKind.expense => 'Expense',
  TransactionKind.income => 'Income',
  TransactionKind.lent => 'Lent',
  TransactionKind.borrowed => 'Borrowed',
};

String _transactionsToCsv(List<FinanceTransaction> transactions) {
  String cell(String value) {
    final safeValue = RegExp(r'^[\t\r ]*[=+\-@]').hasMatch(value)
        ? "'$value"
        : value;
    return '"${safeValue.replaceAll('"', '""')}"';
  }

  final rows = <List<String>>[
    const [
      'Date',
      'Type',
      'Category',
      'Note',
      'Payment method',
      'Amount',
      'Currency',
    ],
    for (final transaction in transactions)
      [
        '${transaction.date.year.toString().padLeft(4, '0')}-${transaction.date.month.toString().padLeft(2, '0')}-${transaction.date.day.toString().padLeft(2, '0')}',
        _kindLabel(transaction.kind),
        transaction.category,
        transaction.note,
        transaction.paymentMethod.name,
        '${transaction.amountMinor ~/ 100}.${(transaction.amountMinor % 100).toString().padLeft(2, '0')}',
        'NPR',
      ],
  ];
  return rows.map((row) => row.map(cell).join(',')).join('\r\n');
}

String _monthShort(DateTime date) => const [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
][date.month - 1];

String formatNpr(int minor) {
  final absolute = minor.abs();
  final rupees = (absolute ~/ 100).toString();
  final grouped = StringBuffer();
  if (rupees.length > 3) {
    final head = rupees.substring(0, rupees.length - 3);
    final firstGroup = head.length % 2 == 0 ? 2 : 1;
    grouped.write(head.substring(0, firstGroup));
    for (var offset = firstGroup; offset < head.length; offset += 2) {
      grouped.write(',${head.substring(offset, offset + 2)}');
    }
    grouped.write(',${rupees.substring(rupees.length - 3)}');
  } else {
    grouped.write(rupees);
  }
  final paisa = (absolute % 100).toString().padLeft(2, '0');
  return '${minor < 0 ? '−' : ''}Rs $grouped.$paisa';
}
