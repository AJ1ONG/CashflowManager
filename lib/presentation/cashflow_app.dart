import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../application/cashflow_service.dart';
import '../domain/engines.dart';
import '../domain/models.dart';

class CashflowApp extends StatelessWidget {
  const CashflowApp({
    super.key,
    required this.service,
    this.now,
    this.nowProvider,
    this.onDispose,
  }) : assert(now == null || nowProvider == null);

  final CashflowService service;
  final DateTime? now;
  final DateTime Function()? nowProvider;
  final VoidCallback? onDispose;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '现金流管理',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF176B52)),
        scaffoldBackgroundColor: const Color(0xFFF4F7F5),
        cardTheme: const CardThemeData(elevation: 0, margin: EdgeInsets.zero),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
        useMaterial3: true,
      ),
      home: _CashflowShell(
        service: service,
        nowProvider: nowProvider ?? () => now ?? DateTime.now(),
        onDispose: onDispose,
      ),
    );
  }
}

class _CashflowShell extends StatefulWidget {
  const _CashflowShell({
    required this.service,
    required this.nowProvider,
    this.onDispose,
  });

  final CashflowService service;
  final DateTime Function() nowProvider;
  final VoidCallback? onDispose;

  @override
  State<_CashflowShell> createState() => _CashflowShellState();
}

class _CashflowShellState extends State<_CashflowShell>
    with WidgetsBindingObserver {
  var _selectedIndex = 0;
  late DateTime _today;

  static const _destinations = [
    (icon: Icons.dashboard_outlined, selected: Icons.dashboard, label: '概览'),
    (icon: Icons.timeline_outlined, selected: Icons.timeline, label: '时间线'),
    (icon: Icons.savings_outlined, selected: Icons.savings, label: '投资'),
    (icon: Icons.settings_outlined, selected: Icons.settings, label: '设置'),
  ];

  @override
  void initState() {
    super.initState();
    _today = _readToday();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant _CashflowShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _today = _readToday();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.onDispose?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = switch (_selectedIndex) {
      0 => _DashboardPage(service: widget.service, today: _today),
      1 => _TimelinePage(
        service: widget.service,
        today: _today,
        onChanged: _refresh,
      ),
      2 => _InvestmentsPage(
        service: widget.service,
        today: _today,
        onChanged: _refresh,
      ),
      _ => _SettingsPage(
        service: widget.service,
        today: _today,
        onChanged: _refresh,
      ),
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        return Scaffold(
          appBar: AppBar(
            title: Text(_destinations[_selectedIndex].label),
            actions: [
              IconButton(
                key: const ValueKey('refresh-data'),
                tooltip: '刷新',
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: wide
              ? Row(
                  children: [
                    NavigationRail(
                      extended: constraints.maxWidth >= 1100,
                      selectedIndex: _selectedIndex,
                      onDestinationSelected: _selectPage,
                      labelType: constraints.maxWidth >= 1100
                          ? NavigationRailLabelType.none
                          : NavigationRailLabelType.selected,
                      leading: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Icon(Icons.account_balance_wallet, size: 30),
                      ),
                      destinations: [
                        for (final destination in _destinations)
                          NavigationRailDestination(
                            icon: Icon(destination.icon),
                            selectedIcon: Icon(destination.selected),
                            label: Text(destination.label),
                          ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: page),
                  ],
                )
              : page,
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: _selectPage,
                  destinations: [
                    for (final destination in _destinations)
                      NavigationDestination(
                        icon: Icon(destination.icon),
                        selectedIcon: Icon(destination.selected),
                        label: destination.label,
                      ),
                  ],
                ),
        );
      },
    );
  }

  void _selectPage(int index) => setState(() => _selectedIndex = index);

  DateTime _readToday() => dateOnly(widget.nowProvider());

  void _refresh() => setState(() => _today = _readToday());
}

class _DashboardPage extends StatefulWidget {
  const _DashboardPage({required this.service, required this.today});

  final CashflowService service;
  final DateTime today;

  @override
  State<_DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<_DashboardPage> {
  BalancePoint? _selectedPoint;

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final today = widget.today;
    final through = today.add(const Duration(days: 90));
    final analysis = service.analyze(
      from: today,
      through: through,
      deployment: service.currentCash.minorUnits < 0
          ? Money.zero
          : service.currentCash,
    );
    final selectedPoint = _selectedPoint;
    final overviewAnalysis = selectedPoint == null
        ? analysis
        : service.analyzeRemainingFromBalance(
            balance: selectedPoint.balance,
            from: selectedPoint.date,
            through: through,
          );
    final overviewDate = selectedPoint?.date ?? today;
    final nextReturn = overviewAnalysis.requiredReturnSchedule.isEmpty
        ? null
        : overviewAnalysis.requiredReturnSchedule.first;
    final temporaryCapital = overviewAnalysis.temporaryDeployableCapital;
    final forecastEvents = service.events
        .where(
          (event) =>
              !event.effectiveDate.isBefore(today) &&
              !event.effectiveDate.isAfter(through) &&
              event.status != CashFlowStatus.settled,
        )
        .toList(growable: false);
    final investmentEventIds = forecastEvents
        .where((event) => service.isInvestmentEvent(event.id))
        .map((event) => event.id)
        .toSet();
    final dueReminders = service.dueReminders(today);
    final returnSchedule = overviewAnalysis.requiredReturnSchedule;

    return _PageFrame(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('未来 90 天资金概览', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth < 600
                  ? 1
                  : constraints.maxWidth < 900
                  ? 2
                  : 3;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: 3,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  mainAxisExtent: 176,
                ),
                itemBuilder: (context, index) => switch (index) {
                  0 => _MetricCard(
                    label: selectedPoint == null ? '当前现金' : '选中日期预计现金',
                    value: overviewAnalysis.currentCash.format(),
                    detail: selectedPoint == null
                        ? null
                        : _formatDate(selectedPoint.date),
                    icon: Icons.account_balance_wallet_outlined,
                    valueKey: const ValueKey('overview-cash-value'),
                  ),
                  1 => _MetricCard(
                    label: '无需回流可投入资金',
                    value: overviewAnalysis.deployableCapital.format(),
                    detail: '截至 ${_formatDate(through)} 无需安排回流',
                    icon: Icons.rocket_launch_outlined,
                    valueKey: const ValueKey('overview-no-return-value'),
                  ),
                  2 => _MetricCard(
                    label: '预留后可投入资金',
                    value: temporaryCapital.format(),
                    detail: _reservedInvestmentDetail(
                      overviewAnalysis.investmentReserve,
                      overviewDate,
                      through,
                      nextReturn,
                    ),
                    icon: Icons.timelapse_outlined,
                    valueKey: const ValueKey('overview-temporary-value'),
                  ),
                  _ => throw StateError('Unexpected dashboard metric'),
                },
              );
            },
          ),
          const SizedBox(height: 24),
          Text('预计现金余额走势', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '最低预计余额 ${analysis.forecast.minimumBalance.format()}'
                    ' · ${_formatDate(analysis.forecast.minimumBalanceDate)}',
                    key: const ValueKey('cash-chart-minimum'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 240,
                    child: _CashBalanceChart(
                      forecast: analysis.forecast,
                      from: today,
                      through: through,
                      returnSchedule: returnSchedule,
                      investmentReserve: overviewAnalysis.investmentReserve,
                      events: forecastEvents,
                      investmentEventIds: investmentEventIds,
                      onSelectionChanged: _selectPoint,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const _CashChartLegend(),
                  const SizedBox(height: 4),
                  ExpansionTile(
                    key: const ValueKey('cash-change-expansion'),
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 8),
                    leading: const Icon(Icons.swap_vert),
                    title: const Text('现金变化节点'),
                    subtitle: Text('${forecastEvents.length} 个未来现金事件'),
                    children: [_CashChangeLegend(events: forecastEvents)],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          _SectionTitle(
            title: selectedPoint == null
                ? '资金回流计划'
                : '${_formatDate(overviewDate)} 起的资金回流计划',
            count: returnSchedule.length,
            key: const ValueKey('return-plan-title'),
          ),
          const SizedBox(height: 4),
          Text(
            returnSchedule.length == 1
                ? '当前预测仅有 1 个回流节点。回流是把投入资金转回可用现金，不会自动记成收入。'
                : '显示从${selectedPoint == null ? '今天' : '选中日期'}开始的全部回流节点；回流不会自动记成收入。',
          ),
          const SizedBox(height: 8),
          Card(
            child: returnSchedule.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('当前计划期内没有必须回流的资金。'),
                  )
                : Column(
                    children: [
                      for (final (index, item) in returnSchedule.indexed)
                        ListTile(
                          key: ValueKey(
                            'return-node-${_formatDate(item.date)}',
                          ),
                          leading: const Icon(Icons.flag_outlined),
                          title: Text(
                            index == 0
                                ? '下一节点 · ${_formatDate(item.date)}'
                                : _formatDate(item.date),
                          ),
                          subtitle: Text(
                            index == 0
                                ? '需准备现金 ${item.cumulativeReturn.format()}'
                                : '需准备现金增加至 ${item.cumulativeReturn.format()}',
                          ),
                          trailing: index == 0
                              ? null
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    const Text('本节点新增'),
                                    Text(
                                      item.incrementalReturn.format(),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ],
                                ),
                        ),
                    ],
                  ),
          ),
          if (dueReminders.isNotEmpty) ...[
            const SizedBox(height: 24),
            _SectionTitle(title: '待处理事项', count: dueReminders.length),
            const SizedBox(height: 4),
            const Text('这里只显示已经到期且仍需要你确认的事项；处理后会自动进入下一状态或从列表消失。'),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  for (final reminder in dueReminders)
                    _ReminderActionTile(
                      reminder: reminder,
                      event: service.eventById(reminder.relatedId)!,
                      isCreditCard: service.isCreditCardEvent(
                        reminder.relatedId,
                      ),
                      isInvestmentContribution: service
                          .isInvestmentContributionEvent(reminder.relatedId),
                      today: today,
                      onResolve: () => _resolveReminder(context, reminder),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _selectPoint(BalancePoint? point) {
    if (_selectedPoint?.date == point?.date) return;
    setState(() => _selectedPoint = point);
  }

  Future<void> _resolveReminder(BuildContext context, Reminder reminder) async {
    final event = widget.service.eventById(reminder.relatedId);
    if (event == null || event.status == CashFlowStatus.settled) {
      setState(() {});
      return;
    }
    final isCreditCard = widget.service.isCreditCardEvent(event.id);
    final isInvestmentContribution = widget.service
        .isInvestmentContributionEvent(event.id);
    final isSettlement = event.status == CashFlowStatus.confirmed;
    final amount = await _showMoneyDialog(
      context,
      title: isInvestmentContribution
          ? isSettlement
                ? '核对旧版投资金额'
                : '确认实际投资金额'
          : isCreditCard
          ? isSettlement
                ? '确认信用卡实际扣款'
                : '确认信用卡账单金额'
          : isSettlement
          ? '记录实际到账/扣款'
          : '确认金额',
      initial: isCreditCard || isInvestmentContribution
          ? -event.effectiveAmount
          : event.effectiveAmount,
      allowNegative: !isCreditCard && !isInvestmentContribution,
    );
    if (amount == null || !context.mounted) return;
    _runAction(context, () {
      if (isInvestmentContribution) {
        widget.service.completeInvestmentContribution(event.id, amount);
      } else if (isCreditCard) {
        if (isSettlement) {
          widget.service.settleCreditCardPayment(event.id, amount);
        } else {
          widget.service.confirmCreditCardBill(event.id, amount);
        }
      } else if (isSettlement) {
        widget.service.settleEvent(event.id, amount);
      } else {
        widget.service.confirmEvent(event.id, amount);
      }
      setState(() {});
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('待处理事项已更新。')));
    });
  }
}

enum _TimelineRange { oneMonth, threeMonths, sixMonths, oneYear, all }

enum _TimelineStatus { all, open, settled }

class _TimelinePage extends StatefulWidget {
  const _TimelinePage({
    required this.service,
    required this.today,
    required this.onChanged,
  });

  final CashflowService service;
  final DateTime today;
  final VoidCallback onChanged;

  @override
  State<_TimelinePage> createState() => _TimelinePageState();
}

class _TimelinePageState extends State<_TimelinePage> {
  var _range = _TimelineRange.oneMonth;
  var _status = _TimelineStatus.all;

  @override
  Widget build(BuildContext context) {
    final allEvents = widget.service.events;
    final from = _timelineFrom(widget.today, _range);
    final through = _timelineThrough(widget.today, _range);
    final eventsInRange = _range == _TimelineRange.all
        ? allEvents
        : allEvents
              .where(
                (event) =>
                    (event.status != CashFlowStatus.settled &&
                        event.effectiveDate.isBefore(widget.today)) ||
                    (!event.effectiveDate.isBefore(from) &&
                        !event.effectiveDate.isAfter(through)),
              )
              .toList(growable: false);
    final events = eventsInRange
        .where(
          (event) => switch (_status) {
            _TimelineStatus.all => true,
            _TimelineStatus.open => event.status != CashFlowStatus.settled,
            _TimelineStatus.settled => event.status == CashFlowStatus.settled,
          },
        )
        .toList(growable: false);
    return _PageFrame(
      child: Column(
        children: [
          _PageHeader(
            title: '现金事件',
            subtitle: '普通事件分确认与结算；投资确认后直接完成并更新现金。',
            actionLabel: '添加事件',
            actionIcon: Icons.add,
            onAction: () => _addEvent(context),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Card(
              child: ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('确认与结算有什么区别？'),
                subtitle: Text(
                  '普通事件确认后，金额已确定但资金尚未收付；结算才会更新现金。投资没有这段间隔，确认实际投入金额时会直接完成结算并扣减现金。信用卡仍按出账与还款分开处理。',
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Wrap(
              spacing: 20,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('日期范围'),
                    const SizedBox(width: 12),
                    DropdownButton<_TimelineRange>(
                      key: const ValueKey('timeline-range'),
                      value: _range,
                      items: [
                        for (final range in _TimelineRange.values)
                          DropdownMenuItem(
                            value: range,
                            child: Text(_timelineRangeText(range)),
                          ),
                      ],
                      onChanged: (value) => setState(() => _range = value!),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('状态'),
                    const SizedBox(width: 12),
                    DropdownButton<_TimelineStatus>(
                      key: const ValueKey('timeline-status'),
                      value: _status,
                      items: [
                        for (final status in _TimelineStatus.values)
                          DropdownMenuItem(
                            value: status,
                            child: Text(_timelineStatusText(status)),
                          ),
                      ],
                      onChanged: (value) => setState(() => _status = value!),
                    ),
                  ],
                ),
                Text('${events.length} 项'),
              ],
            ),
          ),
          Expanded(
            child: events.isEmpty
                ? const _EmptyState(
                    icon: Icons.timeline,
                    title: '还没有现金事件',
                    message: '添加工资、固定支出、奖金或其他未来资金变化。',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    itemCount: events.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) => _EventCard(
                      event: events[index],
                      onConfirm: () =>
                          widget.service.isInvestmentContributionEvent(
                            events[index].id,
                          )
                          ? _completeInvestmentContribution(
                              context,
                              events[index],
                            )
                          : _changeAmount(
                              context,
                              events[index],
                              settle: false,
                            ),
                      onSettle: () =>
                          _changeAmount(context, events[index], settle: true),
                      onHistory: () => _showEventHistory(
                        context,
                        widget.service.revisionsForEvent(events[index].id),
                      ),
                      onEdit: () => _editEvent(context, events[index]),
                      onPost: () => _postSettlement(context, events[index]),
                      onRevert: () => _revertStatus(context, events[index]),
                      isPosted: widget.service.isEventPosted(events[index].id),
                      isInvestmentContribution: widget.service
                          .isInvestmentContributionEvent(events[index].id),
                      isDue:
                          events[index].status != CashFlowStatus.settled &&
                          !events[index].effectiveDate.isAfter(widget.today),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _addEvent(BuildContext context) async {
    final draft = await _showEventDialog(context, widget.today);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      widget.service.createEvent(
        CashFlowEvent(
          id: _newId('event'),
          name: draft.name,
          effectiveDate: draft.date,
          expectedAmount: draft.amount,
        ),
      );
      widget.onChanged();
    });
  }

  Future<void> _editEvent(BuildContext context, CashFlowEvent event) async {
    final draft = await _showEventDialog(
      context,
      event.effectiveDate,
      initial: event,
    );
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      widget.service.editEvent(
        event.id,
        name: draft.name,
        effectiveDate: draft.date,
        amount: draft.amount,
      );
      widget.onChanged();
    });
  }

  Future<void> _changeAmount(
    BuildContext context,
    CashFlowEvent event, {
    required bool settle,
  }) async {
    final amount = await _showMoneyDialog(
      context,
      title: settle ? '记录实际到账/扣款' : '确认金额',
      initial: event.effectiveAmount,
      allowNegative: true,
    );
    if (amount == null || !context.mounted) return;
    _runAction(context, () {
      if (settle) {
        widget.service.settleEvent(event.id, amount);
      } else {
        widget.service.confirmEvent(event.id, amount);
      }
      widget.onChanged();
    });
  }

  Future<void> _completeInvestmentContribution(
    BuildContext context,
    CashFlowEvent event,
  ) async {
    final amount = await _showMoneyDialog(
      context,
      title: event.status == CashFlowStatus.confirmed ? '核对旧版投资金额' : '确认实际投资金额',
      initial: -event.effectiveAmount,
      allowNegative: false,
    );
    if (amount == null || !context.mounted) return;
    _runAction(context, () {
      widget.service.completeInvestmentContribution(event.id, amount);
      widget.onChanged();
    });
  }

  Future<void> _revertStatus(BuildContext context, CashFlowEvent event) async {
    final isInvestmentContribution = widget.service
        .isInvestmentContributionEvent(event.id);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('更正事件状态'),
        content: Text(
          isInvestmentContribution && event.status == CashFlowStatus.settled
              ? '将“${_eventDisplayName(event)}”退回预估状态，并从当前现金撤销这笔投资扣款。原记录仍保留在历史中。'
              : event.status == CashFlowStatus.settled
              ? '将“${_eventDisplayName(event)}”退回已确认状态。原结算记录仍保留在历史中。'
              : '将“${_eventDisplayName(event)}”退回预估状态。原确认记录仍保留在历史中。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('confirm-revert-status'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认更正'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    _runAction(context, () {
      widget.service.revertEventStatus(event.id);
      widget.onChanged();
    });
  }

  Future<void> _postSettlement(
    BuildContext context,
    CashFlowEvent event,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('计入当前现金？'),
        content: Text(
          '这是一条旧版本中尚未同步余额的已结算事件。'
          '将 ${event.actualAmount!.format()} 计入当前现金，且只会计入一次。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('confirm-post-cash'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认计入'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    _runAction(context, () {
      widget.service.postSettledEvent(event.id);
      widget.onChanged();
    });
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({
    required this.event,
    required this.onConfirm,
    required this.onSettle,
    required this.onHistory,
    required this.onEdit,
    required this.onPost,
    required this.onRevert,
    required this.isPosted,
    required this.isInvestmentContribution,
    required this.isDue,
  });

  final CashFlowEvent event;
  final VoidCallback onConfirm;
  final VoidCallback onSettle;
  final VoidCallback onHistory;
  final VoidCallback onEdit;
  final VoidCallback onPost;
  final VoidCallback onRevert;
  final bool isPosted;
  final bool isInvestmentContribution;
  final bool isDue;

  @override
  Widget build(BuildContext context) {
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                _eventDisplayName(event),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(width: 8),
            _StatusChip(status: event.status),
          ],
        ),
        const SizedBox(height: 6),
        Text(_formatDate(event.effectiveDate)),
        if (isDue) ...[
          const SizedBox(height: 4),
          Text(
            '到期待处理',
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (isInvestmentContribution &&
            event.status == CashFlowStatus.confirmed) ...[
          const SizedBox(height: 4),
          Text(
            '旧数据待核对 · 尚未计入当前现金',
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          [
            '预估 ${event.expectedAmount.format()}',
            if (event.confirmedAmount != null)
              '确认 ${event.confirmedAmount!.format()}',
            if (event.actualAmount != null)
              '实际 ${event.actualAmount!.format()}',
          ].join('  ·  '),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
    final actions = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _AmountText(event.effectiveAmount),
        if (event.status != CashFlowStatus.settled)
          if (isInvestmentContribution)
            FilledButton.tonal(
              key: ValueKey('complete-investment-${event.id}'),
              onPressed: onConfirm,
              child: Text(
                event.status == CashFlowStatus.confirmed ? '核对并完成' : '确认投资',
              ),
            )
          else
            TextButton(
              key: ValueKey('confirm-${event.id}'),
              onPressed: onConfirm,
              child: const Text('确认'),
            ),
        if (event.status != CashFlowStatus.settled && !isInvestmentContribution)
          FilledButton.tonal(
            key: ValueKey('settle-${event.id}'),
            onPressed: onSettle,
            child: const Text('结算'),
          ),
        if (event.status == CashFlowStatus.settled && !isPosted)
          FilledButton.tonalIcon(
            key: ValueKey('post-cash-${event.id}'),
            onPressed: onPost,
            icon: const Icon(Icons.account_balance_wallet_outlined),
            label: const Text('计入当前现金'),
          ),
        IconButton(
          key: ValueKey('edit-event-${event.id}'),
          tooltip:
              isInvestmentContribution && event.status == CashFlowStatus.settled
              ? '修正实际投资金额'
              : event.status == CashFlowStatus.settled
              ? '编辑已结算事件'
              : '编辑事件',
          onPressed: onEdit,
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          tooltip: '历史记录',
          onPressed: onHistory,
          icon: const Icon(Icons.history),
        ),
        if (event.status != CashFlowStatus.estimated)
          IconButton(
            key: ValueKey('revert-${event.id}'),
            tooltip: '更正状态',
            onPressed: onRevert,
            icon: const Icon(Icons.undo),
          ),
      ],
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= 620
              ? Row(
                  children: [
                    Expanded(child: info),
                    const SizedBox(width: 16),
                    actions,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    info,
                    const SizedBox(height: 12),
                    Align(alignment: Alignment.centerRight, child: actions),
                  ],
                ),
        ),
      ),
    );
  }
}

class _InvestmentsPage extends StatelessWidget {
  const _InvestmentsPage({
    required this.service,
    required this.today,
    required this.onChanged,
  });

  final CashflowService service;
  final DateTime today;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final investments = service.investments;
    return _PageFrame(
      child: Column(
        children: [
          _PageHeader(
            title: '投资与回流',
            subtitle: '支持单次投资和定投计划；确认投资时会立即结算并更新现金。',
            actionLabel: '新增投资',
            actionIcon: Icons.add,
            onAction: () => _addInvestment(context),
          ),
          Expanded(
            child: investments.isEmpty
                ? const _EmptyState(
                    icon: Icons.savings_outlined,
                    title: '还没有投资记录',
                    message: '可以记录单次投资，或设置周期性定投计划。',
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    itemCount: investments.length,
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 520,
                          mainAxisExtent: 400,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                        ),
                    itemBuilder: (context, index) {
                      final investment = investments[index];
                      final returnEvent = service.events
                          .where(
                            (event) => event.id == '${investment.id}-return',
                          )
                          .firstOrNull;
                      return _InvestmentCard(
                        investment: investment,
                        returnStatus: returnEvent?.status,
                        onPlanEdit: () =>
                            _editInvestmentPlan(context, investment),
                        onPlanStop: () =>
                            _stopInvestmentPlan(context, investment),
                        onUpdate: () => _updateInvestment(context, investment),
                        onRecord: () => _recordReturn(context, investment),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _addInvestment(BuildContext context) async {
    final draft = await _showInvestmentDialog(context, today);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      service.createInvestment(
        Investment(
          id: _newId('investment'),
          name: draft.name,
          principal: draft.principal,
          investmentDate: draft.investmentDate,
          expectedReturn: draft.expectedReturn,
          expectedReturnDate: draft.returnDate,
          frequency: draft.frequency,
          endDate: draft.endDate,
          tradingDaysOnly: draft.tradingDaysOnly,
          reserveDays: draft.reserveDays,
          autoConfirm: draft.autoConfirm,
        ),
        through: draft.investmentDate.add(const Duration(days: 366)),
        asOf: today,
      );
      onChanged();
    });
  }

  Future<void> _updateInvestment(
    BuildContext context,
    Investment investment,
  ) async {
    final draft = await _showInvestmentUpdateDialog(context, investment, today);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      service.updateInvestmentReturn(
        investmentId: investment.id,
        expectedAmount: draft.amount,
        expectedDate: draft.date,
      );
      onChanged();
    });
  }

  Future<void> _editInvestmentPlan(
    BuildContext context,
    Investment investment,
  ) async {
    final draft = await _showInvestmentDialog(
      context,
      today,
      initial: investment,
    );
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      service.updateInvestmentPlan(
        Investment(
          id: investment.id,
          name: draft.name,
          principal: draft.principal,
          investmentDate: draft.investmentDate,
          frequency: draft.frequency,
          endDate: draft.endDate,
          tradingDaysOnly: draft.tradingDaysOnly,
          reserveDays: draft.reserveDays,
          autoConfirm: draft.autoConfirm,
          generationStartDate: draft.changeDate,
        ),
        from: draft.changeDate,
        through: today.add(const Duration(days: 366)),
        asOf: today,
      );
      onChanged();
    });
  }

  Future<void> _recordReturn(
    BuildContext context,
    Investment investment,
  ) async {
    if (!investment.hasReturnPlan) return;
    final draft = await _showInvestmentReturnDialog(context, investment);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      service.recordInvestmentReturn(
        investmentId: investment.id,
        received: draft.received,
        remainingDate: draft.received == investment.expectedReturn!
            ? null
            : draft.remainingDate,
      );
      onChanged();
    });
  }

  Future<void> _stopInvestmentPlan(
    BuildContext context,
    Investment investment,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('停止定投计划？'),
        content: Text(
          '将停止“${investment.name}”，并移除今天起尚未确认的预估期次。'
          '过去、已确认、已结算及历史记录会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('confirm-stop-investment-plan'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认停止'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    _runAction(context, () {
      service.stopInvestmentPlan(investment.id, from: today);
      onChanged();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已停止定投计划“${investment.name}”。')));
    });
  }
}

class _InvestmentCard extends StatelessWidget {
  const _InvestmentCard({
    required this.investment,
    required this.returnStatus,
    required this.onPlanEdit,
    required this.onPlanStop,
    required this.onUpdate,
    required this.onRecord,
  });

  final Investment investment;
  final CashFlowStatus? returnStatus;
  final VoidCallback onPlanEdit;
  final VoidCallback onPlanStop;
  final VoidCallback onUpdate;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    investment.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (investment.isRecurring && investment.isActive)
                  IconButton(
                    key: ValueKey('edit-investment-plan-${investment.id}'),
                    tooltip: '修改定投计划',
                    onPressed: onPlanEdit,
                    icon: const Icon(Icons.edit_outlined),
                  ),
                if (investment.isRecurring)
                  Chip(label: Text(investment.isActive ? '定投计划' : '已停止'))
                else if (returnStatus == null)
                  const Chip(label: Text('未安排回流'))
                else
                  _StatusChip(status: returnStatus!),
              ],
            ),
            const SizedBox(height: 18),
            _LabelValue(
              label: investment.isRecurring ? '每期金额' : '投入本金',
              value: investment.principal.format(),
            ),
            const SizedBox(height: 8),
            if (investment.isRecurring) ...[
              _LabelValue(
                label: '定投频率',
                value: investment.tradingDaysOnly
                    ? '每日（仅中国交易日）'
                    : _investmentFrequencyText(investment.frequency),
              ),
              if (investment.tradingDaysOnly) ...[
                const SizedBox(height: 6),
                Text(
                  '已公布年份按交易所休市日历；未公布年份按周一至周五预估。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 8),
              _LabelValue(
                label: '资金预留',
                value: _investmentReservePeriodText(investment.reserveDays),
              ),
              const SizedBox(height: 8),
              _LabelValue(
                label: '确认方式',
                value: investment.autoConfirm ? '到期自动完成' : '手动确认完成',
              ),
              const SizedBox(height: 8),
              _LabelValue(
                label: '首次执行',
                value: _formatDate(investment.investmentDate),
              ),
              if (investment.endDate != null) ...[
                const SizedBox(height: 8),
                _LabelValue(
                  label: '结束日期',
                  value: _formatDate(investment.endDate!),
                ),
              ],
            ] else if (investment.hasReturnPlan) ...[
              _LabelValue(
                label: '预期回流',
                value: investment.expectedReturn!.format(),
              ),
              const SizedBox(height: 8),
              _LabelValue(
                label: '回流日期',
                value: _formatDate(investment.expectedReturnDate!),
              ),
            ] else
              const Text('长期持有，不计入未来现金流预测。'),
            const Spacer(),
            if (investment.isRecurring && investment.isActive)
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  key: ValueKey('stop-investment-plan-${investment.id}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: onPlanStop,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('停止定投'),
                ),
              )
            else if (!investment.isRecurring && returnStatus == null)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  onPressed: onUpdate,
                  child: const Text('设置回流计划'),
                ),
              )
            else if (!investment.isRecurring &&
                returnStatus != CashFlowStatus.settled)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: onUpdate, child: const Text('延期/更新')),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: onRecord,
                    child: const Text('记录到账'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _SettingsPage extends StatelessWidget {
  const _SettingsPage({
    required this.service,
    required this.today,
    required this.onChanged,
  });

  final CashflowService service;
  final DateTime today;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return _PageFrame(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('基础数据', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Wrap(
                spacing: 24,
                runSpacing: 16,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 280,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '当前现金余额',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          service.currentCash.format(),
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 6),
                        const Text('事件结算会自动增减当前现金；手动更新余额时，差额会记录为已结算的余额校准事件。'),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('set-current-cash'),
                    onPressed: () => _setCurrentCash(context),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('设置余额'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          _SectionTitle(title: '周期收入', count: service.incomeSources.length),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (service.incomeSources.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text('尚未设置周期收入。'),
                    )
                  else
                    for (final income in service.incomeSources)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.payments_outlined),
                        title: Text(income.name),
                        subtitle: Text(
                          '${_frequencyText(income.frequency)} · ${_formatDate(income.startDate)}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(income.expectedAmount.format()),
                            IconButton(
                              key: ValueKey('edit-income-${income.id}'),
                              tooltip: '编辑周期收入',
                              onPressed: () => _editIncome(context, income),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              key: ValueKey('delete-income-${income.id}'),
                              tooltip: '删除周期收入',
                              color: Theme.of(context).colorScheme.error,
                              onPressed: () => _deleteIncome(context, income),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: () => _addIncome(context),
                      icon: const Icon(Icons.add),
                      label: const Text('添加周期收入'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          _SectionTitle(title: '信用卡', count: service.creditCards.length),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (service.creditCards.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text('尚未设置信用卡。'),
                    )
                  else
                    for (final card in service.creditCards)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.credit_card),
                        title: Text(card.name),
                        subtitle: Text(
                          '账单日 ${card.statementDay} · 还款日 ${card.paymentDay}'
                          ' · 未来默认预估 ${card.defaultExpectedBill.format()}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: ValueKey('schedule-card-${card.id}'),
                              tooltip: '安排下一期账单',
                              onPressed: () =>
                                  _scheduleCreditCard(context, card),
                              icon: const Icon(Icons.event_repeat),
                            ),
                            IconButton(
                              key: ValueKey('edit-card-${card.id}'),
                              tooltip: '编辑信用卡设置（仅影响未来预估）',
                              onPressed: () => _editCreditCard(context, card),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              key: ValueKey('correct-card-${card.id}'),
                              tooltip:
                                  service.latestSettledCreditCardPayment(
                                        card.id,
                                      ) ==
                                      null
                                  ? '暂无已结算账单可修正'
                                  : '修正最近已结算账单',
                              onPressed:
                                  service.latestSettledCreditCardPayment(
                                        card.id,
                                      ) ==
                                      null
                                  ? null
                                  : () => _correctCreditCardPayment(
                                      context,
                                      card,
                                    ),
                              icon: const Icon(Icons.price_change_outlined),
                            ),
                            IconButton(
                              key: ValueKey('delete-card-${card.id}'),
                              tooltip: '删除信用卡及未来账单',
                              color: Theme.of(context).colorScheme.error,
                              onPressed: () => _deleteCreditCard(context, card),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: () => _addCreditCard(context),
                      icon: const Icon(Icons.add),
                      label: const Text('添加信用卡'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Card(
            child: ListTile(
              leading: Icon(Icons.storage_outlined),
              title: Text('本地优先存储'),
              subtitle: Text('数据保存在本机 SQLite 中，不需要联网。'),
            ),
          ),
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '数据初始化',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                  const SizedBox(height: 8),
                  const Text('永久清空当前现金、收入、信用卡、投资、现金事件、提醒、入账记录和历史版本。数据库结构会保留。'),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    key: const ValueKey('reset-all-data'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: () => _clearAllData(context),
                    icon: const Icon(Icons.delete_forever_outlined),
                    label: const Text('初始化所有数据'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _setCurrentCash(BuildContext context) async {
    final amount = await _showMoneyDialog(
      context,
      title: '设置当前现金余额',
      initial: service.currentCash,
      allowNegative: false,
    );
    if (amount == null || !context.mounted) return;
    _runAction(context, () {
      service.setCurrentCash(
        balance: amount,
        at: today,
        adjustmentId: _newId('balance-adjustment'),
      );
      onChanged();
    });
  }

  Future<void> _addIncome(BuildContext context) async {
    final draft = await _showIncomeDialog(context, today);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      service.scheduleIncome(
        IncomeSource(
          id: _newId('income'),
          name: draft.name,
          expectedAmount: draft.amount,
          startDate: draft.startDate,
          frequency: draft.frequency,
        ),
        through: draft.startDate.add(const Duration(days: 366)),
      );
      onChanged();
    });
  }

  Future<void> _editIncome(BuildContext context, IncomeSource income) async {
    final draft = await _showIncomeDialog(context, today, initial: income);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      service.updateIncome(
        IncomeSource(
          id: income.id,
          name: draft.name,
          expectedAmount: draft.amount,
          startDate: draft.startDate,
          frequency: draft.frequency,
          mode: income.mode,
          taxProfileId: income.taxProfileId,
          socialInsuranceProfileId: income.socialInsuranceProfileId,
        ),
        from: today,
        through: today.add(const Duration(days: 366)),
      );
      onChanged();
    });
  }

  Future<void> _deleteIncome(BuildContext context, IncomeSource income) async {
    final confirmed = await _showDeletionConfirmation(
      context,
      title: '删除周期收入？',
      message:
          '将停止“${income.name}”后续生成，并删除今天起尚未确认的预估收入。'
          '已确认、已结算和历史记录会保留。',
      confirmKey: const ValueKey('confirm-delete-income'),
    );
    if (confirmed != true || !context.mounted) return;
    _runAction(context, () {
      service.deleteIncome(income.id, from: today);
      onChanged();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已删除周期收入“${income.name}”及未来预估。')));
    });
  }

  Future<void> _addCreditCard(BuildContext context) async {
    final draft = await _showCreditCardDialog(context, today);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      final card = CreditCard(
        id: _newId('card'),
        name: draft.name,
        statementDay: draft.statementDay,
        paymentDay: draft.paymentDay,
        defaultExpectedBill: draft.expectedBill,
      );
      service.addCreditCard(
        card,
        from: today,
        currentBillAmount: draft.currentBillAmount,
        currentBillPaid: draft.currentBillPaid,
      );
      onChanged();
    });
  }

  Future<void> _editCreditCard(BuildContext context, CreditCard card) async {
    final draft = await _showCreditCardDialog(context, today, initial: card);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      service.updateCreditCard(
        CreditCard(
          id: card.id,
          name: draft.name,
          statementDay: draft.statementDay,
          paymentDay: draft.paymentDay,
          defaultExpectedBill: draft.expectedBill,
        ),
        from: today,
      );
      onChanged();
    });
  }

  Future<void> _deleteCreditCard(BuildContext context, CreditCard card) async {
    final confirmed = await _showDeletionConfirmation(
      context,
      title: '删除信用卡？',
      message:
          '将停止“${card.name}”后续生成，并删除尚未出账的预估还款事件。'
          '当前已出账账单、已确认、已结算和历史记录会保留。',
      confirmKey: const ValueKey('confirm-delete-card'),
    );
    if (confirmed != true || !context.mounted) return;
    _runAction(context, () {
      service.deleteCreditCard(card.id, from: today);
      onChanged();
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已删除信用卡“${card.name}”及未来预估。')));
    });
  }

  Future<bool?> _showDeletionConfirmation(
    BuildContext context, {
    required String title,
    required String message,
    required Key confirmKey,
  }) => showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: confirmKey,
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('确认删除'),
        ),
      ],
    ),
  );

  Future<void> _correctCreditCardPayment(
    BuildContext context,
    CreditCard card,
  ) async {
    final event = service.latestSettledCreditCardPayment(card.id);
    if (event == null) return;
    final amount = await _showMoneyDialog(
      context,
      title: '修正最近已结算账单',
      initial: -event.actualAmount!,
      allowNegative: false,
    );
    if (amount == null || !context.mounted) return;
    _runAction(context, () {
      service.correctSettledCreditCardPayment(event.id, amount);
      onChanged();
    });
  }

  void _scheduleCreditCard(BuildContext context, CreditCard card) {
    _runAction(context, () {
      service.scheduleCreditCardStatement(card, card.nextStatementDate(today));
      onChanged();
    });
  }

  Future<void> _clearAllData(BuildContext context) async {
    var confirmation = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('初始化所有数据？'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('此操作不可恢复。所有本地业务数据都会被永久删除。'),
                const SizedBox(height: 16),
                const Text('请输入“初始化”以确认：'),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('reset-confirmation-input'),
                  autofocus: true,
                  decoration: const InputDecoration(hintText: '初始化'),
                  onChanged: (value) =>
                      setDialogState(() => confirmation = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('confirm-reset-all-data'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: confirmation == '初始化'
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: const Text('永久删除并初始化'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !context.mounted) return;

    _runAction(context, () {
      service.clearAllData();
      onChanged();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('所有数据已初始化。')));
    });
  }
}

class _PageFrame extends StatelessWidget {
  const _PageFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: child,
      ),
    );
  }
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.actionIcon,
    required this.onAction,
  });

  final String title;
  final String subtitle;
  final String actionLabel;
  final IconData actionIcon;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 6),
                Text(subtitle),
              ],
            ),
          ),
          const SizedBox(width: 16),
          FilledButton.icon(
            onPressed: onAction,
            icon: Icon(actionIcon),
            label: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    this.detail,
    this.valueKey,
  });

  final String label;
  final String value;
  final IconData icon;
  final String? detail;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            CircleAvatar(child: Icon(icon)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    key: valueKey,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (detail != null) Text(detail!),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReminderActionTile extends StatelessWidget {
  const _ReminderActionTile({
    required this.reminder,
    required this.event,
    required this.isCreditCard,
    required this.isInvestmentContribution,
    required this.today,
    required this.onResolve,
  });

  final Reminder reminder;
  final CashFlowEvent event;
  final bool isCreditCard;
  final bool isInvestmentContribution;
  final DateTime today;
  final VoidCallback onResolve;

  @override
  Widget build(BuildContext context) {
    final overdueDays = dateOnly(today).difference(reminder.dueDate).inDays;
    final dueText = overdueDays == 0 ? '今天到期' : '已逾期 $overdueDays 天';
    final displayName = _eventDisplayName(event);
    final subject = isCreditCard && displayName.endsWith(' 还款')
        ? displayName.substring(0, displayName.length - 3)
        : displayName;
    final title = isInvestmentContribution
        ? event.status == CashFlowStatus.confirmed
              ? '旧版投资待核对：$displayName'
              : '待确认投资：$displayName'
        : isCreditCard
        ? event.status == CashFlowStatus.estimated
              ? '待确认 $subject 账单金额'
              : '待确认 $subject 是否已实际扣款'
        : event.status == CashFlowStatus.estimated
        ? '待确认 $displayName 金额'
        : '待确认 $displayName 是否已实际发生';
    final actionLabel = isInvestmentContribution
        ? event.status == CashFlowStatus.confirmed
              ? '核对并完成'
              : '确认投资'
        : isCreditCard
        ? event.status == CashFlowStatus.estimated
              ? '确认账单'
              : '确认已还款'
        : event.status == CashFlowStatus.estimated
        ? '确认金额'
        : event.effectiveAmount.minorUnits >= 0
        ? '确认到账'
        : '确认已支付';
    final info = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.notification_important_outlined,
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                '$dueText · 应处理日 ${_formatDate(reminder.dueDate)}'
                ' · ${_statusText(event.status)} ${event.effectiveAmount.format()}',
              ),
            ],
          ),
        ),
      ],
    );
    final action = FilledButton.tonal(
      key: ValueKey('resolve-reminder-${reminder.id}'),
      onPressed: onResolve,
      child: Text(actionLabel),
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                info,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerRight, child: action),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: info),
              const SizedBox(width: 16),
              action,
            ],
          );
        },
      ),
    );
  }
}

class _CashBalanceChart extends StatefulWidget {
  const _CashBalanceChart({
    required this.forecast,
    required this.from,
    required this.through,
    required this.returnSchedule,
    required this.investmentReserve,
    required this.events,
    required this.investmentEventIds,
    required this.onSelectionChanged,
  });

  final CashFlowForecast forecast;
  final DateTime from;
  final DateTime through;
  final List<LiquidityRequirement> returnSchedule;
  final Money investmentReserve;
  final List<CashFlowEvent> events;
  final Set<String> investmentEventIds;
  final ValueChanged<BalancePoint?> onSelectionChanged;

  @override
  State<_CashBalanceChart> createState() => _CashBalanceChartState();
}

class _CashChartLegend extends StatelessWidget {
  const _CashChartLegend();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: '图例：预计余额、回流节点、现金事件、当前选择',
      child: Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          _ChartLegendItem(
            marker: Container(width: 18, height: 3, color: colors.primary),
            label: '预计余额',
          ),
          _ChartLegendItem(
            marker: Icon(
              Icons.change_history,
              size: 15,
              color: colors.tertiary,
            ),
            label: '回流节点',
          ),
          _ChartLegendItem(
            marker: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.circle, size: 9, color: Colors.green.shade700),
                const SizedBox(width: 2),
                Icon(Icons.circle, size: 9, color: colors.error),
              ],
            ),
            label: '现金事件',
          ),
          _ChartLegendItem(
            marker: Container(width: 2, height: 15, color: colors.primary),
            label: '当前选择',
          ),
        ],
      ),
    );
  }
}

class _ChartLegendItem extends StatelessWidget {
  const _ChartLegendItem({required this.marker, required this.label});

  final Widget marker;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(width: 20, height: 16, child: Center(child: marker)),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}

class _CashBalanceChartState extends State<_CashBalanceChart> {
  int? _selectedIndex;

  @override
  Widget build(BuildContext context) {
    final selected = _selectedIndex == null
        ? null
        : widget.forecast.points[_selectedIndex!];
    final nextRequirement = selected == null
        ? null
        : _nextRequirement(widget.returnSchedule, selected.date);
    final deploymentAssumption = widget.investmentReserve.minorUnits == 0
        ? '若在选中日期投入全部预计现金'
        : '若在选中日期投入预留后的可投入现金';
    final selectedEvents = selected == null
        ? const <CashFlowEvent>[]
        : widget.events
              .where((event) => dateOnly(event.effectiveDate) == selected.date)
              .toList(growable: false);
    final selectedInvestmentEvents = selectedEvents
        .where((event) => widget.investmentEventIds.contains(event.id))
        .toList(growable: false);
    final selectedCashEvents = selectedEvents
        .where((event) => !widget.investmentEventIds.contains(event.id))
        .toList(growable: false);
    var investmentOutflow = Money.zero;
    var investmentInflow = Money.zero;
    for (final event in selectedInvestmentEvents) {
      final amount = event.effectiveAmount;
      if (amount.minorUnits < 0) {
        investmentOutflow += amount;
      } else if (amount.minorUnits > 0) {
        investmentInflow += amount;
      }
    }
    final selectedEventSemantics = [
      if (investmentOutflow != Money.zero)
        '投资投入合计${_signedMoney(investmentOutflow)}',
      if (investmentInflow != Money.zero)
        '投资回流合计${_signedMoney(investmentInflow)}',
      if (selectedCashEvents.isNotEmpty)
        '现金事件：${selectedCashEvents.map((event) => '${_eventDisplayName(event)}${_signedMoney(event.effectiveAmount)}').join('、')}',
    ].join('，');
    return Semantics(
      label: selected == null
          ? '${_formatDate(widget.from)} 至 ${_formatDate(widget.through)}预计现金余额，'
                '最低 ${widget.forecast.minimumBalance.format()}'
          : '${_formatDate(selected.date)}预计余额${selected.balance.format()}'
                '${selectedEventSemantics.isEmpty ? '' : '，现金变化：$selectedEventSemantics'}'
                '${nextRequirement == null ? '，$deploymentAssumption，至${_formatDate(widget.through)}无需回流' : '，$deploymentAssumption，${_returnDeadlineText(selected.date, nextRequirement)}'}',
      liveRegion: selected != null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final selectedX = _selectedIndex == null
              ? 0.0
              : _chartXForIndex(
                  _selectedIndex!,
                  widget.forecast.points.length,
                  size,
                );
          return MouseRegion(
            cursor: SystemMouseCursors.precise,
            onHover: (event) => _selectAt(event.localPosition, size),
            onExit: (_) => _clearSelection(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) => _selectAt(details.localPosition, size),
              onPanStart: (details) => _selectAt(details.localPosition, size),
              onPanUpdate: (details) => _selectAt(details.localPosition, size),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      key: const ValueKey('cash-balance-chart'),
                      painter: _CashBalanceChartPainter(
                        forecast: widget.forecast,
                        colorScheme: Theme.of(context).colorScheme,
                        selectedIndex: _selectedIndex,
                        returnSchedule: widget.returnSchedule,
                        events: widget.events,
                      ),
                    ),
                  ),
                  if (selected != null)
                    Positioned(
                      key: const ValueKey('cash-chart-tooltip'),
                      left: (selectedX - 110).clamp(
                        0,
                        math.max(0, size.width - 220),
                      ),
                      top: 4,
                      child: IgnorePointer(
                        child: SizedBox(
                          width: 220,
                          child: Card(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainer,
                            elevation: 3,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _formatDate(selected.date),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                  ),
                                  Text(
                                    selected.balance.format(),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelLarge,
                                  ),
                                  if (investmentOutflow != Money.zero ||
                                      investmentInflow != Money.zero) ...[
                                    const Divider(height: 10),
                                    Text(
                                      '投资变化',
                                      key: const ValueKey(
                                        'cash-tooltip-investment-title',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    if (investmentOutflow != Money.zero)
                                      Text(
                                        '投入合计  ${_signedMoney(investmentOutflow)}',
                                        key: const ValueKey(
                                          'cash-tooltip-investment-outflow',
                                        ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    if (investmentInflow != Money.zero)
                                      Text(
                                        '回流合计  ${_signedMoney(investmentInflow)}',
                                        key: const ValueKey(
                                          'cash-tooltip-investment-inflow',
                                        ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                  ],
                                  if (selectedCashEvents.isNotEmpty) ...[
                                    const Divider(height: 10),
                                    Text(
                                      '现金事件',
                                      key: const ValueKey(
                                        'cash-tooltip-events-title',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    for (final event in selectedCashEvents.take(
                                      3,
                                    ))
                                      Text(
                                        '${_eventDisplayName(event)}  ${_signedMoney(event.effectiveAmount)}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    if (selectedCashEvents.length > 3)
                                      Text(
                                        '另有 ${selectedCashEvents.length - 3} 项现金事件',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                  ],
                                  const SizedBox(height: 3),
                                  Text(
                                    nextRequirement == null
                                        ? '$deploymentAssumption：'
                                              '至 ${_formatDate(widget.through)} 无需回流'
                                        : '$deploymentAssumption：'
                                              '${_returnDeadlineText(selected.date, nextRequirement)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _selectAt(Offset position, Size size) {
    if (widget.forecast.points.isEmpty || size.isEmpty) return;
    final index = _chartIndexAt(
      position.dx,
      widget.forecast.points.length,
      size,
    );
    if (index == _selectedIndex) return;
    setState(() => _selectedIndex = index);
    widget.onSelectionChanged(widget.forecast.points[index]);
  }

  void _clearSelection() {
    if (_selectedIndex == null) return;
    setState(() => _selectedIndex = null);
    widget.onSelectionChanged(null);
  }
}

class _CashBalanceChartPainter extends CustomPainter {
  const _CashBalanceChartPainter({
    required this.forecast,
    required this.colorScheme,
    required this.selectedIndex,
    required this.returnSchedule,
    required this.events,
  });

  final CashFlowForecast forecast;
  final ColorScheme colorScheme;
  final int? selectedIndex;
  final List<LiquidityRequirement> returnSchedule;
  final List<CashFlowEvent> events;

  @override
  void paint(Canvas canvas, Size size) {
    if (forecast.points.isEmpty || size.isEmpty) return;
    final plot = _chartPlot(size);
    final balances = forecast.points
        .map((point) => point.balance.minorUnits)
        .toList(growable: false);
    var minimum = balances.reduce(math.min);
    var maximum = balances.reduce(math.max);
    minimum = math.min(minimum, 0);
    maximum = math.max(maximum, 0);
    if (minimum == maximum) {
      minimum -= 100;
      maximum += 100;
    }
    final span = maximum - minimum;
    final pointCount = forecast.points.length;

    double xFor(int index) => _chartXForIndex(index, pointCount, size);
    double yFor(int amount) =>
        plot.bottom - plot.height * (amount - minimum) / span;

    final firstDate = forecast.points.first.date;
    final lastDate = forecast.points.last.date;
    for (final requirement in returnSchedule.where(
      (item) => !item.date.isBefore(firstDate) && !item.date.isAfter(lastDate),
    )) {
      final index = math.max(
        0,
        math.min(pointCount - 1, requirement.date.difference(firstDate).inDays),
      );
      final x = xFor(index);
      final markerPaint = Paint()
        ..color = colorScheme.tertiary.withValues(alpha: 0.9)
        ..strokeWidth = 1.5;
      _drawDashedVerticalLine(canvas, x, plot.top, plot.bottom, markerPaint);
      final marker = Path()
        ..moveTo(x - 5, plot.top)
        ..lineTo(x + 5, plot.top)
        ..lineTo(x, plot.top + 8)
        ..close();
      canvas.drawPath(marker, markerPaint..style = PaintingStyle.fill);
    }

    final gridPaint = Paint()
      ..color = colorScheme.outlineVariant.withValues(alpha: 0.4)
      ..strokeWidth = 1;
    for (var index = 0; index <= 4; index++) {
      final y = plot.top + plot.height * index / 4;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      final amount = Money(maximum - (span * index / 4).round());
      _paintChartText(
        canvas,
        _compactMoney(amount),
        Offset(0, y - 7),
        colorScheme.onSurfaceVariant,
        maxWidth: plot.left - 6,
      );
    }

    if (minimum < 0 && maximum > 0) {
      final zeroY = yFor(0);
      canvas.drawLine(
        Offset(plot.left, zeroY),
        Offset(plot.right, zeroY),
        Paint()
          ..color = colorScheme.error.withValues(alpha: 0.65)
          ..strokeWidth = 1.5,
      );
    }

    final path = Path();
    var previousY = yFor(balances.first);
    path.moveTo(xFor(0), previousY);
    for (var index = 1; index < pointCount; index++) {
      final x = xFor(index);
      final y = yFor(balances[index]);
      path.lineTo(x, previousY);
      path.lineTo(x, y);
      previousY = y;
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = colorScheme.primary
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );

    final eventDeltas = <DateTime, int>{};
    for (final event in events) {
      final date = dateOnly(event.effectiveDate);
      if (date.isBefore(firstDate) || date.isAfter(lastDate)) continue;
      eventDeltas.update(
        date,
        (amount) => amount + event.effectiveAmount.minorUnits,
        ifAbsent: () => event.effectiveAmount.minorUnits,
      );
    }
    for (final entry in eventDeltas.entries) {
      final index = entry.key.difference(firstDate).inDays;
      final color = entry.value >= 0
          ? Colors.green.shade700
          : colorScheme.error;
      canvas.drawCircle(
        Offset(xFor(index), yFor(balances[index])),
        5,
        Paint()..color = color,
      );
      canvas.drawCircle(
        Offset(xFor(index), yFor(balances[index])),
        7,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    final minimumIndex = forecast.points.indexWhere(
      (point) => point.date == forecast.minimumBalanceDate,
    );
    if (minimumIndex >= 0) {
      final minimumX = xFor(minimumIndex);
      final minimumY = yFor(balances[minimumIndex]);
      canvas.drawCircle(
        Offset(minimumX, minimumY),
        4.5,
        Paint()..color = colorScheme.error,
      );
      _paintChartText(
        canvas,
        '最低 ${_compactMoney(Money(balances[minimumIndex]))}',
        Offset(
          (minimumX + 7).clamp(plot.left, plot.right - 70),
          (minimumY - 18).clamp(plot.top, plot.bottom - 14),
        ),
        colorScheme.error,
        maxWidth: 70,
      );
    }

    final tickIndexes = <int>{
      0,
      ((pointCount - 1) / 3).round(),
      ((pointCount - 1) * 2 / 3).round(),
      pointCount - 1,
    };
    for (final index in tickIndexes) {
      final x = xFor(index);
      canvas.drawLine(
        Offset(x, plot.top),
        Offset(x, plot.bottom),
        gridPaint..color = colorScheme.outlineVariant.withValues(alpha: 0.18),
      );
      final label = _shortDate(forecast.points[index].date);
      final painter = _chartTextPainter(label, colorScheme.onSurfaceVariant)
        ..layout();
      painter.paint(
        canvas,
        Offset(
          (x - painter.width / 2).clamp(plot.left, plot.right - painter.width),
          plot.bottom + 8,
        ),
      );
    }

    if (selectedIndex case final index?) {
      final x = xFor(index);
      final y = yFor(balances[index]);
      canvas.drawLine(
        Offset(x, plot.top),
        Offset(x, plot.bottom),
        Paint()
          ..color = colorScheme.primary.withValues(alpha: 0.75)
          ..strokeWidth = 1.5,
      );
      canvas.drawCircle(Offset(x, y), 5, Paint()..color = colorScheme.primary);
    }
  }

  @override
  bool shouldRepaint(_CashBalanceChartPainter oldDelegate) =>
      oldDelegate.forecast != forecast ||
      oldDelegate.colorScheme != colorScheme ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.returnSchedule != returnSchedule ||
      oldDelegate.events != events;
}

void _drawDashedVerticalLine(
  Canvas canvas,
  double x,
  double top,
  double bottom,
  Paint paint,
) {
  for (var y = top; y < bottom; y += 8) {
    canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 4, bottom)), paint);
  }
}

class _CashChangeLegend extends StatelessWidget {
  const _CashChangeLegend({required this.events});

  final List<CashFlowEvent> events;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (events.isEmpty)
          const Text('未来 90 天没有预估或已确认的现金事件。')
        else
          for (final event in events)
            Padding(
              key: ValueKey('cash-change-${event.id}'),
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    event.effectiveAmount.minorUnits >= 0
                        ? Icons.arrow_circle_up_outlined
                        : Icons.arrow_circle_down_outlined,
                    size: 18,
                    color: event.effectiveAmount.minorUnits >= 0
                        ? Colors.green.shade700
                        : Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${_formatDate(event.effectiveDate)} · ${_eventDisplayName(event)} · ${_statusText(event.status)}',
                    ),
                  ),
                  const SizedBox(width: 8),
                  _AmountText(event.effectiveAmount),
                ],
              ),
            ),
      ],
    );
  }
}

LiquidityRequirement? _nextRequirement(
  List<LiquidityRequirement> requirements,
  DateTime from,
) {
  for (final requirement in requirements) {
    if (!requirement.date.isBefore(dateOnly(from))) return requirement;
  }
  return null;
}

String _returnDeadlineText(DateTime from, LiquidityRequirement requirement) {
  final days = dateOnly(requirement.date).difference(dateOnly(from)).inDays;
  final deadline = days == 0 ? '今天' : '$days 天内';
  return '$deadline需回流 ${requirement.incrementalReturn.format()}';
}

String _temporaryInvestmentDetail(
  DateTime from,
  DateTime through,
  LiquidityRequirement? nextRequirement,
) {
  if (nextRequirement == null) {
    return '至 ${_formatDate(through)} 无需安排回流';
  }
  final days = nextRequirement.date.difference(dateOnly(from)).inDays;
  final duration = days == 0 ? '仅可投入至今天' : '可投入 $days 天';
  return '$duration · ${_formatDate(nextRequirement.date)} 前需回流 '
      '${nextRequirement.incrementalReturn.format()}';
}

String _reservedInvestmentDetail(
  Money reserve,
  DateTime from,
  DateTime through,
  LiquidityRequirement? nextRequirement,
) {
  final temporaryDetail = _temporaryInvestmentDetail(
    from,
    through,
    nextRequirement,
  );
  return reserve.minorUnits == 0
      ? temporaryDetail
      : '已预留定投 ${reserve.format()} · $temporaryDetail';
}

Rect _chartPlot(Size size) =>
    Rect.fromLTRB(76, 12, size.width - 12, size.height - 34);

double _chartXForIndex(int index, int pointCount, Size size) {
  final plot = _chartPlot(size);
  return pointCount == 1
      ? plot.left
      : plot.left + plot.width * index / (pointCount - 1);
}

int _chartIndexAt(double x, int pointCount, Size size) {
  if (pointCount <= 1) return 0;
  final plot = _chartPlot(size);
  final ratio = ((x - plot.left) / plot.width).clamp(0.0, 1.0);
  return (ratio * (pointCount - 1)).round();
}

String _signedMoney(Money amount) =>
    amount.minorUnits > 0 ? '+${amount.format()}' : amount.format();

String _compactMoney(Money amount) {
  final absolute = amount.minorUnits.abs();
  if (absolute < 1000000) return amount.format();
  final tenthsOfWan = absolute * 10 ~/ 1000000;
  final sign = amount.minorUnits < 0 ? '-' : '';
  return '$sign¥${tenthsOfWan ~/ 10}.${tenthsOfWan % 10}万';
}

TextPainter _chartTextPainter(String text, Color color) => TextPainter(
  text: TextSpan(
    text: text,
    style: TextStyle(fontSize: 10, color: color),
  ),
  textDirection: TextDirection.ltr,
  maxLines: 1,
);

void _paintChartText(
  Canvas canvas,
  String text,
  Offset offset,
  Color color, {
  double maxWidth = 56,
}) {
  final painter = _chartTextPainter(text, color)..layout(maxWidth: maxWidth);
  painter.paint(canvas, offset);
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({super.key, required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        Text('$count 项'),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final CashFlowStatus status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      CashFlowStatus.estimated => Theme.of(context).colorScheme.secondary,
      CashFlowStatus.confirmed => Colors.orange.shade800,
      CashFlowStatus.settled => Colors.green.shade700,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        _statusText(status),
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _AmountText extends StatelessWidget {
  const _AmountText(this.amount);

  final Money amount;

  @override
  Widget build(BuildContext context) {
    return Text(
      amount.format(),
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: amount.minorUnits >= 0
            ? Colors.green.shade700
            : Theme.of(context).colorScheme.error,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _LabelValue extends StatelessWidget {
  const _LabelValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    );
  }
}

Future<_EventDraft?> _showEventDialog(
  BuildContext context,
  DateTime initialDate, {
  CashFlowEvent? initial,
}) async {
  final formKey = GlobalKey<FormState>();
  var name = initial == null ? '' : _eventDisplayName(initial);
  var amount = initial == null ? '' : _decimalText(initial.effectiveAmount);
  var date = initial?.effectiveDate ?? initialDate;
  final result = await showDialog<_EventDraft>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(initial == null ? '添加现金事件' : '编辑现金事件'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const ValueKey('event-name'),
                  initialValue: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: '名称'),
                  validator: _requiredText,
                  onChanged: (value) => name = value,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('event-amount'),
                  initialValue: amount,
                  decoration: InputDecoration(
                    labelText: initial == null ? '金额' : '当前状态金额',
                    hintText: '收入填正数，支出填负数',
                    helperText: initial == null
                        ? null
                        : switch (initial.status) {
                            CashFlowStatus.estimated => '本次修改预估金额',
                            CashFlowStatus.confirmed => '本次修改确认金额，保留原预估',
                            CashFlowStatus.settled => '本次修改实际金额，保留原预估和确认',
                          },
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  validator: (value) => _moneyError(value, allowNegative: true),
                  onChanged: (value) => amount = value,
                ),
                const SizedBox(height: 12),
                _DateField(
                  label: '发生日期',
                  date: date,
                  onChanged: (value) => setDialogState(() => date = value),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('save-event'),
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(
                context,
                _EventDraft(
                  name: name.trim(),
                  amount: Money.tryParse(amount)!,
                  date: date,
                ),
              );
            },
            child: Text(initial == null ? '保存' : '保存修正'),
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<Money?> _showMoneyDialog(
  BuildContext context, {
  required String title,
  required Money initial,
  required bool allowNegative,
}) async {
  final formKey = GlobalKey<FormState>();
  var amount = _decimalText(initial);
  final result = await showDialog<Money>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 360,
        child: Form(
          key: formKey,
          child: TextFormField(
            key: const ValueKey('money-input'),
            initialValue: amount,
            autofocus: true,
            decoration: const InputDecoration(labelText: '金额'),
            keyboardType: TextInputType.numberWithOptions(
              decimal: true,
              signed: allowNegative,
            ),
            validator: (value) =>
                _moneyError(value, allowNegative: allowNegative),
            onChanged: (value) => amount = value,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('save-money'),
          onPressed: () {
            if (!formKey.currentState!.validate()) return;
            Navigator.pop(context, Money.tryParse(amount));
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
  return result;
}

Future<void> _showEventHistory(
  BuildContext context,
  List<CashFlowEventRevision> revisions,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('事件历史'),
      content: SizedBox(
        width: 520,
        height: 360,
        child: revisions.isEmpty
            ? const Center(child: Text('暂无历史记录。'))
            : ListView.builder(
                itemCount: revisions.length,
                itemBuilder: (context, index) {
                  final revision = revisions[index];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(child: Text('${index + 1}')),
                    title: Text(_actionText(revision.action)),
                    subtitle: Text(
                      '${_formatDate(revision.event.effectiveDate)} · ${_statusText(revision.event.status)}',
                    ),
                    trailing: Text(revision.event.effectiveAmount.format()),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

class _DateField extends StatelessWidget {
  const _DateField({
    super.key,
    required this.label,
    required this.date,
    required this.onChanged,
  });

  final String label;
  final DateTime date;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () async {
        final selected = await showDatePicker(
          context: context,
          initialDate: date,
          firstDate: DateTime.utc(2000),
          lastDate: DateTime.utc(2100, 12, 31),
        );
        if (selected != null) onChanged(dateOnly(selected));
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: const Icon(Icons.calendar_today_outlined),
        ),
        child: Text(_formatDate(date)),
      ),
    );
  }
}

class _EventDraft {
  const _EventDraft({
    required this.name,
    required this.amount,
    required this.date,
  });

  final String name;
  final Money amount;
  final DateTime date;
}

Future<_InvestmentDraft?> _showInvestmentDialog(
  BuildContext context,
  DateTime today, {
  Investment? initial,
}) async {
  final formKey = GlobalKey<FormState>();
  var name = initial?.name ?? '';
  var principal = initial == null ? '' : _decimalText(initial.principal);
  var expectedReturn = initial?.expectedReturn == null
      ? ''
      : _decimalText(initial!.expectedReturn!);
  var isRecurring = initial?.isRecurring ?? false;
  var frequency = initial?.frequency ?? InvestmentFrequency.monthly;
  var tradingDaysOnly = initial?.tradingDaysOnly ?? false;
  var reserveDays = initial?.reserveDays ?? 14;
  var autoConfirm = initial?.autoConfirm ?? false;
  var hasEndDate = initial?.endDate != null;
  var hasReturnPlan = initial?.hasReturnPlan ?? false;
  var investmentDate = initial?.investmentDate ?? today;
  var endDate = initial?.endDate ?? today.add(const Duration(days: 366));
  var returnDate =
      initial?.expectedReturnDate ?? today.add(const Duration(days: 30));
  var changeDate = today;
  final result = await showDialog<_InvestmentDraft>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(initial == null ? '新增投资' : '修改定投计划'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    key: const ValueKey('investment-name'),
                    initialValue: name,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: '名称'),
                    validator: _requiredText,
                    onChanged: (value) => name = value,
                  ),
                  const SizedBox(height: 12),
                  if (initial == null)
                    SwitchListTile(
                      key: const ValueKey('investment-recurring-plan'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('设置定投计划'),
                      subtitle: const Text('每期投入会作为预估支出进入现金预测。'),
                      value: isRecurring,
                      onChanged: (value) => setDialogState(() {
                        isRecurring = value;
                        if (value) hasReturnPlan = false;
                      }),
                    )
                  else ...[
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('修改会从指定日期生效；过去已结算金额的差额会同步修正当前现金。'),
                    ),
                    const SizedBox(height: 12),
                    _DateField(
                      key: const ValueKey('investment-change-date'),
                      label: '修改生效日期',
                      date: changeDate,
                      onChanged: (value) =>
                          setDialogState(() => changeDate = value),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const ValueKey('investment-principal'),
                    initialValue: principal,
                    decoration: InputDecoration(
                      labelText: isRecurring ? '每期投入金额' : '投入本金',
                    ),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: (value) => _moneyError(
                      value,
                      allowNegative: false,
                      requirePositive: true,
                    ),
                    onChanged: (value) => principal = value,
                  ),
                  const SizedBox(height: 12),
                  _DateField(
                    label: isRecurring ? '首次定投日期' : '投资日期',
                    date: investmentDate,
                    onChanged: (value) =>
                        setDialogState(() => investmentDate = value),
                  ),
                  if (isRecurring) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<InvestmentFrequency>(
                      key: const ValueKey('investment-frequency'),
                      initialValue: frequency,
                      decoration: const InputDecoration(labelText: '定投频率'),
                      items: [
                        for (final value in InvestmentFrequency.values.where(
                          (value) => value != InvestmentFrequency.once,
                        ))
                          DropdownMenuItem(
                            value: value,
                            child: Text(_investmentFrequencyText(value)),
                          ),
                      ],
                      onChanged: (value) => setDialogState(() {
                        frequency = value!;
                        if (frequency != InvestmentFrequency.daily) {
                          tradingDaysOnly = false;
                        }
                      }),
                    ),
                    if (frequency == InvestmentFrequency.daily) ...[
                      const SizedBox(height: 12),
                      SwitchListTile(
                        key: const ValueKey('investment-trading-days-only'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('仅在中国交易日定投'),
                        subtitle: const Text(
                          '排除周末和交易所已公布的休市日；'
                          '尚未公布日历的年份按周一至周五预估。',
                        ),
                        value: tradingDaysOnly,
                        onChanged: (value) =>
                            setDialogState(() => tradingDaysOnly = value),
                      ),
                    ],
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      key: const ValueKey('investment-reserve-period'),
                      initialValue: reserveDays,
                      decoration: const InputDecoration(
                        labelText: '定投资金预留周期',
                        helperText: '周期内的定投资金会预先保留，回流计划按周期合并。',
                      ),
                      items: const [
                        DropdownMenuItem(value: 7, child: Text('1 周')),
                        DropdownMenuItem(value: 14, child: Text('2 周')),
                        DropdownMenuItem(value: 30, child: Text('1 个月')),
                      ],
                      onChanged: (value) =>
                          setDialogState(() => reserveDays = value!),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      key: const ValueKey('investment-auto-confirm'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('到期自动完成投资'),
                      subtitle: const Text('到达定投日期后按计划金额完成投资，并自动扣减当前现金。'),
                      value: autoConfirm,
                      onChanged: (value) =>
                          setDialogState(() => autoConfirm = value),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      key: const ValueKey('investment-end-enabled'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('设置结束日期'),
                      subtitle: const Text('不设置结束日期时，计划将持续定投，直到你手动停止。'),
                      value: hasEndDate,
                      onChanged: (value) =>
                          setDialogState(() => hasEndDate = value),
                    ),
                    if (hasEndDate) ...[
                      const SizedBox(height: 12),
                      _DateField(
                        label: '定投结束日期',
                        date: endDate,
                        onChanged: (value) =>
                            setDialogState(() => endDate = value),
                      ),
                    ],
                  ] else ...[
                    const SizedBox(height: 12),
                    SwitchListTile(
                      key: const ValueKey('investment-return-plan'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('设置预期回流计划'),
                      subtitle: const Text('关闭时按长期持有处理，不计入未来现金流预测。'),
                      value: hasReturnPlan,
                      onChanged: (value) =>
                          setDialogState(() => hasReturnPlan = value),
                    ),
                  ],
                  if (!isRecurring && hasReturnPlan) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      decoration: const InputDecoration(labelText: '预期回流金额'),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) =>
                          _moneyError(value, allowNegative: false),
                      onChanged: (value) => expectedReturn = value,
                    ),
                    const SizedBox(height: 12),
                    _DateField(
                      label: '预期回流日期',
                      date: returnDate,
                      onChanged: (value) =>
                          setDialogState(() => returnDate = value),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('save-investment'),
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              if (hasReturnPlan && returnDate.isBefore(investmentDate)) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('回流日期不能早于投资日期。')));
                return;
              }
              if (isRecurring &&
                  hasEndDate &&
                  endDate.isBefore(investmentDate)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('结束日期不能早于首次定投日期。')),
                );
                return;
              }
              Navigator.pop(
                context,
                _InvestmentDraft(
                  name: name.trim(),
                  principal: Money.tryParse(principal)!,
                  investmentDate: investmentDate,
                  expectedReturn: hasReturnPlan
                      ? Money.tryParse(expectedReturn)!
                      : null,
                  returnDate: hasReturnPlan ? returnDate : null,
                  frequency: isRecurring ? frequency : InvestmentFrequency.once,
                  endDate: isRecurring && hasEndDate ? endDate : null,
                  tradingDaysOnly: isRecurring && tradingDaysOnly,
                  reserveDays: reserveDays,
                  autoConfirm: isRecurring && autoConfirm,
                  changeDate: changeDate,
                ),
              );
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<_AmountDateDraft?> _showInvestmentUpdateDialog(
  BuildContext context,
  Investment investment,
  DateTime today,
) async {
  final formKey = GlobalKey<FormState>();
  var amount = _decimalText(investment.expectedReturn ?? investment.principal);
  var date =
      investment.expectedReturnDate ?? today.add(const Duration(days: 30));
  final result = await showDialog<_AmountDateDraft>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('更新预期回流'),
        content: SizedBox(
          width: 400,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: amount,
                  decoration: const InputDecoration(labelText: '预期回流金额'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (value) =>
                      _moneyError(value, allowNegative: false),
                  onChanged: (value) => amount = value,
                ),
                const SizedBox(height: 12),
                _DateField(
                  label: '回流日期',
                  date: date,
                  onChanged: (value) => setDialogState(() => date = value),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(
                context,
                _AmountDateDraft(amount: Money.tryParse(amount)!, date: date),
              );
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<_InvestmentReturnDraft?> _showInvestmentReturnDialog(
  BuildContext context,
  Investment investment,
) async {
  final formKey = GlobalKey<FormState>();
  final expectedReturn = investment.expectedReturn!;
  final expectedReturnDate = investment.expectedReturnDate!;
  var received = _decimalText(expectedReturn);
  var remainingDate = expectedReturnDate.add(const Duration(days: 7));
  final result = await showDialog<_InvestmentReturnDraft>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('记录投资到账'),
        content: SizedBox(
          width: 400,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: received,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: '实际到账金额',
                    helperText: '预期 ${expectedReturn.format()}',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (value) {
                    final basic = _moneyError(value, allowNegative: false);
                    if (basic != null) return basic;
                    if (Money.tryParse(value!)!.compareTo(expectedReturn) > 0) {
                      return '到账金额不能超过预期回流';
                    }
                    return null;
                  },
                  onChanged: (value) => received = value,
                ),
                const SizedBox(height: 12),
                _DateField(
                  label: '剩余金额预计日期（部分到账时使用）',
                  date: remainingDate,
                  onChanged: (value) =>
                      setDialogState(() => remainingDate = value),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              final amount = Money.tryParse(received)!;
              if (amount != expectedReturn &&
                  !remainingDate.isAfter(expectedReturnDate)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('剩余金额日期必须晚于原回流日期。')),
                );
                return;
              }
              Navigator.pop(
                context,
                _InvestmentReturnDraft(
                  received: amount,
                  remainingDate: remainingDate,
                ),
              );
            },
            child: const Text('记录到账'),
          ),
        ],
      ),
    ),
  );
  return result;
}

class _InvestmentDraft {
  const _InvestmentDraft({
    required this.name,
    required this.principal,
    required this.investmentDate,
    required this.expectedReturn,
    required this.returnDate,
    required this.frequency,
    required this.endDate,
    required this.tradingDaysOnly,
    required this.reserveDays,
    required this.autoConfirm,
    required this.changeDate,
  });

  final String name;
  final Money principal;
  final DateTime investmentDate;
  final Money? expectedReturn;
  final DateTime? returnDate;
  final InvestmentFrequency frequency;
  final DateTime? endDate;
  final bool tradingDaysOnly;
  final int reserveDays;
  final bool autoConfirm;
  final DateTime changeDate;
}

class _AmountDateDraft {
  const _AmountDateDraft({required this.amount, required this.date});

  final Money amount;
  final DateTime date;
}

class _InvestmentReturnDraft {
  const _InvestmentReturnDraft({
    required this.received,
    required this.remainingDate,
  });

  final Money received;
  final DateTime remainingDate;
}

Future<_IncomeDraft?> _showIncomeDialog(
  BuildContext context,
  DateTime today, {
  IncomeSource? initial,
}) async {
  final formKey = GlobalKey<FormState>();
  var name = initial?.name ?? '';
  var amount = initial == null ? '' : _decimalText(initial.expectedAmount);
  var startDate = initial?.startDate ?? today;
  var frequency = initial?.frequency ?? RecurrenceFrequency.monthly;
  final result = await showDialog<_IncomeDraft>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(initial == null ? '添加周期收入' : '编辑周期收入'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const ValueKey('income-name'),
                  initialValue: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: '收入名称'),
                  validator: _requiredText,
                  onChanged: (value) => name = value,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('income-amount'),
                  initialValue: amount,
                  decoration: const InputDecoration(
                    labelText: '预计到手金额',
                    helperText: '实际进入银行卡的税后金额',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (value) => _moneyError(
                    value,
                    allowNegative: false,
                    requirePositive: true,
                  ),
                  onChanged: (value) => amount = value,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<RecurrenceFrequency>(
                  key: const ValueKey('income-frequency'),
                  initialValue: frequency,
                  decoration: const InputDecoration(labelText: '频率'),
                  items: [
                    for (final value in RecurrenceFrequency.values)
                      DropdownMenuItem(
                        value: value,
                        child: Text(_frequencyText(value)),
                      ),
                  ],
                  onChanged: (value) => frequency = value!,
                ),
                const SizedBox(height: 12),
                _DateField(
                  label: '首次到账日期',
                  date: startDate,
                  onChanged: (value) => setDialogState(() => startDate = value),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('save-income'),
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(
                context,
                _IncomeDraft(
                  name: name.trim(),
                  amount: Money.tryParse(amount)!,
                  startDate: startDate,
                  frequency: frequency,
                ),
              );
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<_CreditCardDraft?> _showCreditCardDialog(
  BuildContext context,
  DateTime today, {
  CreditCard? initial,
}) async {
  final formKey = GlobalKey<FormState>();
  var name = initial?.name ?? '';
  var expectedBill = initial == null
      ? ''
      : _decimalText(initial.defaultExpectedBill);
  var statementDay = '${initial?.statementDay ?? today.day}';
  var paymentDay = '${initial?.paymentDay ?? 5}';
  var currentBillAmount = '';
  bool? currentBillPaid;
  final result = await showDialog<_CreditCardDraft>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) {
        final parsedStatementDay = int.tryParse(statementDay);
        final parsedPaymentDay = int.tryParse(paymentDay);
        final schedulingCard =
            initial == null &&
                parsedStatementDay != null &&
                parsedStatementDay >= 1 &&
                parsedStatementDay <= 31 &&
                parsedPaymentDay != null &&
                parsedPaymentDay >= 1 &&
                parsedPaymentDay <= 31
            ? CreditCard(
                id: 'draft',
                name: 'draft',
                statementDay: parsedStatementDay,
                paymentDay: parsedPaymentDay,
                defaultExpectedBill: Money.zero,
              )
            : null;
        final currentStatement = schedulingCard?.latestStatementAwaitingPayment(
          today,
        );
        final currentPaymentDate = currentStatement == null
            ? null
            : schedulingCard!.paymentDateForStatement(currentStatement);
        return AlertDialog(
          title: Text(initial == null ? '添加信用卡' : '编辑信用卡'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      key: const ValueKey('card-name'),
                      initialValue: name,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: '信用卡名称'),
                      validator: _requiredText,
                      onChanged: (value) => name = value,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('card-expected-bill'),
                      initialValue: expectedBill,
                      decoration: const InputDecoration(labelText: '预估账单金额'),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) =>
                          _moneyError(value, allowNegative: false),
                      onChanged: (value) => expectedBill = value,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('card-statement-day'),
                            initialValue: statementDay,
                            decoration: const InputDecoration(labelText: '账单日'),
                            keyboardType: TextInputType.number,
                            validator: _dayError,
                            onChanged: (value) =>
                                setDialogState(() => statementDay = value),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            key: const ValueKey('card-payment-day'),
                            initialValue: paymentDay,
                            decoration: const InputDecoration(labelText: '还款日'),
                            keyboardType: TextInputType.number,
                            validator: _dayError,
                            onChanged: (value) =>
                                setDialogState(() => paymentDay = value),
                          ),
                        ),
                      ],
                    ),
                    if (currentStatement != null) ...[
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '确认当前账期',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${_formatDate(currentStatement)} 已出账，'
                          '${_formatDate(currentPaymentDate!)} 还款。',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('card-current-bill'),
                        initialValue: currentBillAmount,
                        decoration: const InputDecoration(
                          labelText: '本期实际账单金额',
                          helperText: '仅用于本期；以后仍使用上面的预估金额',
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        validator: (value) =>
                            _moneyError(value, allowNegative: false),
                        onChanged: (value) => currentBillAmount = value,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<bool>(
                        key: const ValueKey('card-current-paid'),
                        initialValue: currentBillPaid,
                        decoration: const InputDecoration(
                          labelText: '本期是否已经还款',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: false,
                            child: Text('尚未还款（保留为未来扣款）'),
                          ),
                          DropdownMenuItem(
                            value: true,
                            child: Text('已经还款（立即更新当前现金）'),
                          ),
                        ],
                        validator: (value) =>
                            value == null ? '请选择本期是否已经还款' : null,
                        onChanged: (value) => currentBillPaid = value,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('save-card'),
              onPressed: () {
                if (!formKey.currentState!.validate()) return;
                Navigator.pop(
                  context,
                  _CreditCardDraft(
                    name: name.trim(),
                    expectedBill: Money.tryParse(expectedBill)!,
                    statementDay: int.parse(statementDay),
                    paymentDay: int.parse(paymentDay),
                    currentBillAmount: currentStatement == null
                        ? null
                        : Money.tryParse(currentBillAmount),
                    currentBillPaid: currentStatement == null
                        ? null
                        : currentBillPaid,
                  ),
                );
              },
              child: const Text('保存'),
            ),
          ],
        );
      },
    ),
  );
  return result;
}

class _IncomeDraft {
  const _IncomeDraft({
    required this.name,
    required this.amount,
    required this.startDate,
    required this.frequency,
  });

  final String name;
  final Money amount;
  final DateTime startDate;
  final RecurrenceFrequency frequency;
}

class _CreditCardDraft {
  const _CreditCardDraft({
    required this.name,
    required this.expectedBill,
    required this.statementDay,
    required this.paymentDay,
    required this.currentBillAmount,
    required this.currentBillPaid,
  });

  final String name;
  final Money expectedBill;
  final int statementDay;
  final int paymentDay;
  final Money? currentBillAmount;
  final bool? currentBillPaid;
}

String? _requiredText(String? value) =>
    value == null || value.trim().isEmpty ? '此项不能为空' : null;

String? _moneyError(
  String? value, {
  required bool allowNegative,
  bool requirePositive = false,
}) {
  final amount = Money.tryParse(value ?? '');
  if (amount == null) return '请输入最多两位小数的金额';
  if (!allowNegative && amount.minorUnits < 0) return '金额不能为负数';
  if (requirePositive && amount.minorUnits <= 0) return '金额必须大于零';
  return null;
}

String? _dayError(String? value) {
  final day = int.tryParse(value ?? '');
  return day == null || day < 1 || day > 31 ? '请输入 1–31' : null;
}

void _runAction(BuildContext context, VoidCallback action) {
  try {
    action();
  } catch (error) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('操作失败：$error')));
  }
}

String _newId(String prefix) =>
    '$prefix-${DateTime.now().microsecondsSinceEpoch}';

String _decimalText(Money amount) {
  final absolute = amount.minorUnits.abs();
  final value =
      '${absolute ~/ 100}.${(absolute % 100).toString().padLeft(2, '0')}';
  return amount.minorUnits < 0 ? '-$value' : value;
}

String _formatDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _eventDisplayName(CashFlowEvent event) =>
    event.name.trim().toLowerCase() == 'balance adjustment'
    ? '现金余额调整'
    : event.name;

String _shortDate(DateTime date) => '${date.month}/${date.day}';

DateTime _timelineThrough(DateTime today, _TimelineRange range) =>
    switch (range) {
      _TimelineRange.oneMonth => clampedDate(
        today.year,
        today.month + 1,
        today.day,
      ),
      _TimelineRange.threeMonths => clampedDate(
        today.year,
        today.month + 3,
        today.day,
      ),
      _TimelineRange.sixMonths => clampedDate(
        today.year,
        today.month + 6,
        today.day,
      ),
      _TimelineRange.oneYear => clampedDate(
        today.year + 1,
        today.month,
        today.day,
      ),
      _TimelineRange.all => DateTime.utc(9999, 12, 31),
    };

DateTime _timelineFrom(DateTime today, _TimelineRange range) => switch (range) {
  _TimelineRange.oneMonth => clampedDate(
    today.year,
    today.month - 1,
    today.day,
  ),
  _TimelineRange.threeMonths => clampedDate(
    today.year,
    today.month - 3,
    today.day,
  ),
  _TimelineRange.sixMonths => clampedDate(
    today.year,
    today.month - 6,
    today.day,
  ),
  _TimelineRange.oneYear => clampedDate(today.year - 1, today.month, today.day),
  _TimelineRange.all => DateTime.utc(1),
};

String _timelineRangeText(_TimelineRange range) => switch (range) {
  _TimelineRange.oneMonth => '前后 1 个月',
  _TimelineRange.threeMonths => '前后 3 个月',
  _TimelineRange.sixMonths => '前后 6 个月',
  _TimelineRange.oneYear => '前后 1 年',
  _TimelineRange.all => '全部',
};

String _timelineStatusText(_TimelineStatus status) => switch (status) {
  _TimelineStatus.all => '全部状态',
  _TimelineStatus.open => '待处理',
  _TimelineStatus.settled => '已结算',
};

String _statusText(CashFlowStatus status) => switch (status) {
  CashFlowStatus.estimated => '预估',
  CashFlowStatus.confirmed => '已确认',
  CashFlowStatus.settled => '已结算',
};

String _frequencyText(RecurrenceFrequency frequency) => switch (frequency) {
  RecurrenceFrequency.once => '一次',
  RecurrenceFrequency.monthly => '每月',
  RecurrenceFrequency.yearly => '每年',
};

String _investmentFrequencyText(InvestmentFrequency frequency) =>
    switch (frequency) {
      InvestmentFrequency.once => '单次',
      InvestmentFrequency.daily => '每日',
      InvestmentFrequency.weekly => '每周',
      InvestmentFrequency.monthly => '每月',
      InvestmentFrequency.yearly => '每年',
    };

String _investmentReservePeriodText(int days) => switch (days) {
  7 => '1 周',
  14 => '2 周',
  30 => '1 个月',
  _ => '$days 天',
};

String _actionText(String action) => switch (action) {
  'manual_created' => '手动创建',
  'confirmed' => '确认金额',
  'settled' => '记录结算',
  'event_edited' => '编辑事件',
  'status_reverted' => '更正状态',
  'credit_card_estimated' => '信用卡预估',
  'credit_card_confirmed' => '信用卡账单确认',
  'credit_card_settled' => '信用卡还款',
  'credit_card_corrected' => '修正信用卡实际扣款',
  'investment_created' => '创建投资',
  'investment_plan_generated' => '定投计划生成',
  'investment_plan_updated' => '修改定投计划',
  'investment_plan_auto_confirmed' => '旧版定投自动确认',
  'investment_plan_auto_completed' => '定投到期自动完成',
  'investment_contribution_completed' => '确认并完成投资',
  'investment_legacy_confirmation_completed' => '核对并完成旧版投资',
  'investment_plan_amount_corrected' => '修正定投实际金额',
  'investment_return_updated' => '更新投资回流',
  'investment_return_recorded' => '记录投资到账',
  'balance_adjusted' => '余额校准',
  'rule_generated' => '周期规则生成',
  _ => action,
};
