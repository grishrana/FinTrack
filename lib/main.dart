import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'store.dart';

const _evergreen = Color(0xFF183A35);
const _mist = Color(0xFFE8F0E9);
const _paper = Color(0xFFFAF8F1);
const _vermilion = Color(0xFFD8573F);
const _ink = Color(0xFF182320);
const _muted = Color(0xFF65736E);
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
        final light = ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.light,
          surface: _paper,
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
            scaffoldBackgroundColor: _paper,
            appBarTheme: const AppBarTheme(
              backgroundColor: _paper,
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
  Timer? _syncTimer;
  List<FinanceTransaction> _transactions = const [];
  List<String> _frequentNotes = const [];
  final Set<String> _selectedTransactions = {};
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  int _selectedPage = 0;
  bool _ready = false;
  bool _syncing = false;
  bool _syncHadError = false;
  bool _isForeground = true;
  bool _refreshPending = false;
  bool _sheetView = false;
  String? _categoryFilter;
  PaymentMethod? _paymentModeFilter;
  String? _creditCategoryFilter;
  PaymentMethod? _creditPaymentModeFilter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_ready && _isForeground && _store.syncConfigured && !_syncing) {
        _reload();
      }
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
    if (_isForeground && _ready && _store.syncConfigured) _reload();
  }

  Future<void> _initialize() async {
    await _store.initialize();
    _appThemeMode.value = _store.themeMode;
    _appAccentColor.value = Color(_store.accentColorValue);
    _frequentNotes = await _store.loadFrequentNotes();
    await _reload();
    if (mounted) setState(() => _ready = true);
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
    final value = await showModalBottomSheet<FinanceTransaction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => TransactionForm(
        existing: current,
        initialKind: initialKind,
        expenseCategories: _store.expenseCategories,
        noteSuggestions: _frequentNotes,
        idFactory: _store.createTransactionId,
      ),
    );
    if (value == null) return;
    if (!mounted) return;
    setState(() => _month = DateTime(value.date.year, value.date.month));
    try {
      await _store.saveTransaction(value, previous: current);
      _frequentNotes = await _store.loadFrequentNotes();
      await _reload();
      _showMessage(
        current == null
            ? '${_kindLabel(value.kind)} saved.'
            : 'Transaction updated.',
      );
    } catch (_) {
      await _reload();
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
      _showMessage('Transaction deleted.');
    } catch (_) {
      await _reload();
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
      _showMessage(
        '${selected.length} transaction${selected.length == 1 ? '' : 's'} deleted.',
      );
    } catch (_) {
      await _reload();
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
    final pages = [
      _transactionsPage(),
      _summaryPage(),
      _creditsPage(),
      _settingsPage(),
    ];

    return Scaffold(
      appBar: AppBar(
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
                onPressed: _syncing ? null : () => _reload(showStatus: true),
                icon: _syncing
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _syncHadError ? Icons.cloud_off_outlined : Icons.sync,
                        color: _syncHadError ? _vermilion : _evergreen,
                      ),
              ),
            ),
        ],
      ),
      body: Row(
        children: [
          if (wide)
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
          if (wide) const VerticalDivider(width: 1),
          Expanded(
            child: IndexedStack(index: _selectedPage, children: pages),
          ),
        ],
      ),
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
      floatingActionButton: _selectedPage == 0
          ? FloatingActionButton.extended(
              onPressed: _openEntryForm,
              icon: const Icon(Icons.add),
              label: const Text('Add expense'),
            )
          : null,
    );
  }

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
    final contentWidth = MediaQuery.sizeOf(context).width >= 840
        ? 1080.0
        : 700.0;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: contentWidth),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 110),
          children: [
            _monthSelector(),
            const SizedBox(height: 12),
            _monthBalanceCard(income, expenses),
            if (monthEntries.isNotEmpty) ...[
              const SizedBox(height: 12),
              _categoryPaymentFilters(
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
              ),
            ],
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Recent transactions',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                PopupMenuButton<bool>(
                  tooltip: 'Export CSV',
                  icon: const Icon(Icons.ios_share_outlined),
                  onSelected: (year) => _exportCsv(wholeYear: year),
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: false,
                      child: Text('Export ${_monthName(_month)}'),
                    ),
                    PopupMenuItem(
                      value: true,
                      child: Text('Export ${_month.year}'),
                    ),
                  ],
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
                Text(
                  '${visible.length} of ${monthEntries.length} this month',
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(color: _muted),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_sheetView && selected.isNotEmpty) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Text('${selected.length} selected'),
                      const Spacer(),
                      if (selected.length == 1)
                        TextButton.icon(
                          onPressed: () =>
                              _editSelectedTransaction(selected.single),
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
            if (_store.syncConfigured) ...[
              const SizedBox(height: 14),
              _syncFooter(),
            ],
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
  }) => Row(
    children: [
      Expanded(
        child: DropdownButtonFormField<String?>(
          initialValue: categoryValue,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: categoryLabel,
            prefixIcon: Icon(Icons.category_outlined),
            isDense: true,
          ),
          items: [
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('All categories'),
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
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          showCheckboxColumn: true,
          onSelectAll: (selected) => setState(() {
            if (selected == true) {
              _selectedTransactions.addAll(rows.map((row) => row.id));
            } else {
              _selectedTransactions.removeAll(rows.map((row) => row.id));
            }
          }),
          columnSpacing: 22,
          columns: const [
            DataColumn(label: Text('Date')),
            DataColumn(label: Text('Category')),
            DataColumn(label: Text('Type')),
            DataColumn(label: Text('Note')),
            DataColumn(label: Text('Method')),
            DataColumn(label: Text('Amount'), numeric: true),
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
                    Text(t.note.isEmpty ? '—' : t.note),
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
                    ),
                  ),
                ),
                Text(
                  '${transaction.kind == TransactionKind.income || transaction.kind == TransactionKind.lent ? '+' : '−'}${formatNpr(transaction.amountMinor)}',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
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
          ).textTheme.labelSmall?.copyWith(color: _muted, letterSpacing: .5),
        ),
        const SizedBox(height: 2),
        Text(value, style: Theme.of(context).textTheme.bodyMedium),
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
        style: Theme.of(
          context,
        ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        transaction.note.isEmpty
            ? _kindLabel(transaction.kind)
            : transaction.category,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: _muted),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${transaction.kind == TransactionKind.income || transaction.kind == TransactionKind.lent ? '+' : '−'}${formatNpr(transaction.amountMinor)}',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: color,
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

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 850),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            _monthSelector(),
            const SizedBox(height: 14),
            Card(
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
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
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
            ),
            const SizedBox(height: 12),
            _budgetCard(total),
            const SizedBox(height: 22),
            Text(
              'By category',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            if (sorted.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Category totals will show here after you add expenses.',
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(color: _muted),
                  ),
                ),
              )
            else
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      for (var index = 0; index < sorted.length; index++) ...[
                        _CategoryTotal(
                          category: sorted[index].key,
                          amount: sorted[index].value,
                          total: total,
                        ),
                        if (index < sorted.length - 1)
                          const SizedBox(height: 19),
                      ],
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 22),
            _dailyNetSection(daily),
          ],
        ),
      ),
    );
  }

  Widget _dailyNetSection(List<_DailyTotals> days) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Daily expense & net',
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          'Net expense = expenses minus income for that day.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: _muted),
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
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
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
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                ],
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
        constraints: const BoxConstraints(maxWidth: 850),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
          children: [
            _monthSelector(),
            const SizedBox(height: 14),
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
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Credits this month',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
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
            Text(
              'Credit records',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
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
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () =>
                  _openEntryForm(initialKind: TransactionKind.lent),
              icon: const Icon(Icons.add),
              label: const Text('Add credit record'),
            ),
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
    final selected = await showDialog<Color>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, updateDialog) {
          final preview = HSVColor.fromAHSV(1, hue, saturation, .72).toColor();
          return AlertDialog(
            title: const Text('Customize accent color'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: CircleAvatar(
                    radius: 26,
                    backgroundColor: preview,
                    child: const Icon(
                      Icons.color_lens_outlined,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text('Hue · ${hue.round()}°'),
                Slider(
                  value: hue,
                  max: 360,
                  divisions: 360,
                  onChanged: (value) => updateDialog(() => hue = value),
                ),
                Text('Intensity · ${(saturation * 100).round()}%'),
                Slider(
                  value: saturation,
                  min: .2,
                  max: 1,
                  divisions: 80,
                  onChanged: (value) => updateDialog(() => saturation = value),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, preview),
                child: const Text('Apply'),
              ),
            ],
          );
        },
      ),
    );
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
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
          children: [
            Text(
              'Settings',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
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
                          ? 'FinTrack keeps its event log in a FinTrack folder inside this location. Syncthing can share it with your other devices; this app does not use a paid cloud service.'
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
                            'Transactions are stored as readable files in app storage and the folder you choose. Protect that folder with your device account and Syncthing settings.',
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
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final isCredit =
        _kind == TransactionKind.lent || _kind == TransactionKind.borrowed;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, max(20, bottomInset + 16)),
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
