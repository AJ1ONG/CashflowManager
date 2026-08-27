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
    this.onDispose,
  });

  final CashflowService service;
  final DateTime? now;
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
        today: dateOnly(now ?? DateTime.now()),
        onDispose: onDispose,
      ),
    );
  }
}

class _CashflowShell extends StatefulWidget {
  const _CashflowShell({
    required this.service,
    required this.today,
    this.onDispose,
  });

  final CashflowService service;
  final DateTime today;
  final VoidCallback? onDispose;

  @override
  State<_CashflowShell> createState() => _CashflowShellState();
}

class _CashflowShellState extends State<_CashflowShell> {
  var _selectedIndex = 0;

  static const _destinations = [
    (icon: Icons.dashboard_outlined, selected: Icons.dashboard, label: '概览'),
    (icon: Icons.timeline_outlined, selected: Icons.timeline, label: '时间线'),
    (icon: Icons.savings_outlined, selected: Icons.savings, label: '投资'),
    (icon: Icons.settings_outlined, selected: Icons.settings, label: '设置'),
  ];

  @override
  void dispose() {
    widget.onDispose?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = switch (_selectedIndex) {
      0 => _DashboardPage(service: widget.service, today: widget.today),
      1 => _TimelinePage(
        service: widget.service,
        today: widget.today,
        onChanged: _refresh,
      ),
      2 => _InvestmentsPage(
        service: widget.service,
        today: widget.today,
        onChanged: _refresh,
      ),
      _ => _SettingsPage(
        service: widget.service,
        today: widget.today,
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

  void _refresh() => setState(() {});
}

class _DashboardPage extends StatelessWidget {
  const _DashboardPage({required this.service, required this.today});

  final CashflowService service;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final through = today.add(const Duration(days: 90));
    final analysis = service.analyze(
      from: today,
      through: through,
      deployment: service.currentCash,
    );
    final forecastEvents = service.events
        .where(
          (event) =>
              !event.effectiveDate.isBefore(today) &&
              !event.effectiveDate.isAfter(through) &&
              event.status != CashFlowStatus.settled,
        )
        .toList(growable: false);
    final upcoming = forecastEvents.take(6).toList(growable: false);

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
                  mainAxisExtent: 132,
                ),
                itemBuilder: (context, index) => switch (index) {
                  0 => _MetricCard(
                    label: '当前现金',
                    value: analysis.currentCash.format(),
                    icon: Icons.account_balance_wallet_outlined,
                  ),
                  1 => _MetricCard(
                    label: '可投入资金',
                    value: analysis.deployableCapital.format(),
                    icon: Icons.rocket_launch_outlined,
                  ),
                  _ => _MetricCard(
                    label: '未来最低余额',
                    value: analysis.forecast.minimumBalance.format(),
                    detail: _formatDate(analysis.forecast.minimumBalanceDate),
                    icon: Icons.south_east,
                  ),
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
                  _ReturnRequirementSummary(
                    from: today,
                    requirements: analysis.requiredReturnSchedule,
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 240,
                    child: _CashBalanceChart(
                      forecast: analysis.forecast,
                      from: today,
                      through: through,
                      returnSchedule: analysis.requiredReturnSchedule,
                      events: forecastEvents,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _CashChangeLegend(events: forecastEvents),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          _SectionTitle(
            title: '资金回流节点',
            count: analysis.requiredReturnSchedule.length,
          ),
          const SizedBox(height: 4),
          const Text('“回流”指把已投入的资金转回可用现金，以便按时支付后续现金事件；这里只提示期限和金额，不会自动记成收入。'),
          const SizedBox(height: 8),
          Card(
            child: analysis.requiredReturnSchedule.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('当前计划期内没有必须回流的资金。'),
                  )
                : Column(
                    children: [
                      for (final item in analysis.requiredReturnSchedule)
                        ListTile(
                          leading: const Icon(Icons.flag_outlined),
                          title: Text(_formatDate(item.date)),
                          subtitle: Text(
                            '该节点新增需转回 ${item.incrementalReturn.format()}',
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              const Text('截至该日累计'),
                              Text(
                                item.cumulativeReturn.format(),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 24),
          _SectionTitle(title: '近期现金事件', count: upcoming.length),
          const SizedBox(height: 8),
          Card(
            child: upcoming.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('还没有未来现金事件，请到“时间线”添加。'),
                  )
                : Column(
                    children: [
                      for (final event in upcoming)
                        ListTile(
                          leading: Icon(
                            event.effectiveAmount.minorUnits >= 0
                                ? Icons.arrow_downward
                                : Icons.arrow_upward,
                          ),
                          title: Text(event.name),
                          subtitle: Text(
                            '${_formatDate(event.effectiveDate)} · ${_statusText(event.status)}',
                          ),
                          trailing: _AmountText(event.effectiveAmount),
                        ),
                    ],
                  ),
          ),
          if (service.reminders.any(
            (reminder) => !reminder.dueDate.isAfter(today),
          )) ...[
            const SizedBox(height: 24),
            _SectionTitle(
              title: '到期与逾期提醒',
              count: service.reminders
                  .where((reminder) => !reminder.dueDate.isAfter(today))
                  .length,
            ),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  for (final reminder
                      in service.reminders
                          .where((reminder) => !reminder.dueDate.isAfter(today))
                          .take(6))
                    ListTile(
                      leading: const Icon(Icons.notifications_none),
                      title: Text(reminder.title),
                      trailing: Text(_formatDate(reminder.dueDate)),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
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
            subtitle: '预估 → 已确认 → 已结算，每次变化及后续修正都会保留历史。',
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
                  '确认：金额已经确定，但资金还没有实际收付。结算：资金已经实际到账或扣款，并同步增减当前现金。已结算事件不会删除，仍可查询、编辑和查看历史。',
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
                          _changeAmount(context, events[index], settle: false),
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

  Future<void> _revertStatus(BuildContext context, CashFlowEvent event) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('更正事件状态'),
        content: Text(
          event.status == CashFlowStatus.settled
              ? '将“${event.name}”退回已确认状态。原结算记录仍保留在历史中。'
              : '将“${event.name}”退回预估状态。原确认记录仍保留在历史中。',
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
                event.name,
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
          TextButton(
            key: ValueKey('confirm-${event.id}'),
            onPressed: onConfirm,
            child: const Text('确认'),
          ),
        if (event.status != CashFlowStatus.settled)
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
          tooltip: event.status == CashFlowStatus.settled ? '编辑已结算事件' : '编辑事件',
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
            title: '投资回流',
            subtitle: '可长期持有或设置回流计划；到期不会自动结算。',
            actionLabel: '新增投资',
            actionIcon: Icons.add,
            onAction: () => _addInvestment(context),
          ),
          Expanded(
            child: investments.isEmpty
                ? const _EmptyState(
                    icon: Icons.savings_outlined,
                    title: '还没有投资记录',
                    message: '新增投资会记录本金支出，回流计划可以稍后设置。',
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    itemCount: investments.length,
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 520,
                          mainAxisExtent: 250,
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
        ),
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
}

class _InvestmentCard extends StatelessWidget {
  const _InvestmentCard({
    required this.investment,
    required this.returnStatus,
    required this.onUpdate,
    required this.onRecord,
  });

  final Investment investment;
  final CashFlowStatus? returnStatus;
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
                if (returnStatus == null)
                  const Chip(label: Text('未安排回流'))
                else
                  _StatusChip(status: returnStatus!),
              ],
            ),
            const SizedBox(height: 18),
            _LabelValue(label: '投入本金', value: investment.principal.format()),
            const SizedBox(height: 8),
            if (investment.hasReturnPlan) ...[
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
            if (returnStatus == null)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  onPressed: onUpdate,
                  child: const Text('设置回流计划'),
                ),
              )
            else if (returnStatus != CashFlowStatus.settled)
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

  Future<void> _addCreditCard(BuildContext context) async {
    final draft = await _showCreditCardDialog(context, today);
    if (draft == null || !context.mounted) return;
    _runAction(context, () {
      service.addCreditCard(
        CreditCard(
          id: _newId('card'),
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
  });

  final String label;
  final String value;
  final IconData icon;
  final String? detail;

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
                  Text(value, style: Theme.of(context).textTheme.titleLarge),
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

class _CashBalanceChart extends StatefulWidget {
  const _CashBalanceChart({
    required this.forecast,
    required this.from,
    required this.through,
    required this.returnSchedule,
    required this.events,
  });

  final CashFlowForecast forecast;
  final DateTime from;
  final DateTime through;
  final List<LiquidityRequirement> returnSchedule;
  final List<CashFlowEvent> events;

  @override
  State<_CashBalanceChart> createState() => _CashBalanceChartState();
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
    final selectedEvents = selected == null
        ? const <CashFlowEvent>[]
        : widget.events
              .where((event) => dateOnly(event.effectiveDate) == selected.date)
              .toList(growable: false);
    return Semantics(
      label: selected == null
          ? '${_formatDate(widget.from)} 至 ${_formatDate(widget.through)}预计现金余额，'
                '最低 ${widget.forecast.minimumBalance.format()}'
          : '${_formatDate(selected.date)}预计余额${selected.balance.format()}'
                '${selectedEvents.isEmpty ? '' : '，现金变化：${selectedEvents.map((event) => event.name).join('、')}'}'
                '${nextRequirement == null ? '，之后无需回流' : '，${_returnDeadlineText(selected.date, nextRequirement)}'}',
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
            onExit: (_) => setState(() => _selectedIndex = null),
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
                                  if (selectedEvents.isNotEmpty) ...[
                                    const Divider(height: 10),
                                    for (final event in selectedEvents.take(3))
                                      Text(
                                        '${event.name}  ${event.effectiveAmount.format()}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    if (selectedEvents.length > 3)
                                      Text(
                                        '另有 ${selectedEvents.length - 3} 项现金事件',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                  ],
                                  const SizedBox(height: 3),
                                  Text(
                                    nextRequirement == null
                                        ? '此后无资金回流要求'
                                        : _returnDeadlineText(
                                            selected.date,
                                            nextRequirement,
                                          ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                  ),
                                  if (nextRequirement != null)
                                    Text(
                                      '截至节点累计 ${nextRequirement.cumulativeReturn.format()}',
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
    if (index != _selectedIndex) setState(() => _selectedIndex = index);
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
        ..color = colorScheme.tertiary
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), markerPaint);
      final marker = Path()
        ..moveTo(x - 5, plot.top)
        ..lineTo(x + 5, plot.top)
        ..lineTo(x, plot.top + 8)
        ..close();
      canvas.drawPath(marker, markerPaint..style = PaintingStyle.fill);
    }

    final gridPaint = Paint()
      ..color = colorScheme.outlineVariant.withValues(alpha: 0.7)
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
      canvas.drawCircle(
        Offset(xFor(minimumIndex), yFor(balances[minimumIndex])),
        4.5,
        Paint()..color = colorScheme.error,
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
        gridPaint..color = colorScheme.outlineVariant.withValues(alpha: 0.35),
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

class _CashChangeLegend extends StatelessWidget {
  const _CashChangeLegend({required this.events});

  final List<CashFlowEvent> events;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('现金变化节点', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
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
                      '${_formatDate(event.effectiveDate)} · ${event.name} · ${_statusText(event.status)}',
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

class _ReturnRequirementSummary extends StatelessWidget {
  const _ReturnRequirementSummary({
    required this.from,
    required this.requirements,
  });

  final DateTime from;
  final List<LiquidityRequirement> requirements;

  @override
  Widget build(BuildContext context) {
    final next = _nextRequirement(requirements, from);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          next == null ? Icons.check_circle_outline : Icons.flag_outlined,
          size: 20,
          color: next == null
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.tertiary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            next == null
                ? '若将当前现金全部投入，未来 90 天无需安排资金回流。'
                : '若将当前现金全部投入：${_returnDeadlineText(from, next)}；'
                      '截至 ${_formatDate(next.date)} 累计需回流 ${next.cumulativeReturn.format()}。',
            key: const ValueKey('cash-chart-return-summary'),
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
  const _SectionTitle({required this.title, required this.count});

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
  var name = initial?.name ?? '';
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
  DateTime today,
) async {
  final formKey = GlobalKey<FormState>();
  var name = '';
  var principal = '';
  var expectedReturn = '';
  var hasReturnPlan = false;
  var investmentDate = today;
  var returnDate = today.add(const Duration(days: 30));
  final result = await showDialog<_InvestmentDraft>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('新增投资'),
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
                    autofocus: true,
                    decoration: const InputDecoration(labelText: '名称'),
                    validator: _requiredText,
                    onChanged: (value) => name = value,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const ValueKey('investment-principal'),
                    decoration: const InputDecoration(labelText: '投入本金'),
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
                    label: '投资日期',
                    date: investmentDate,
                    onChanged: (value) =>
                        setDialogState(() => investmentDate = value),
                  ),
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
                  if (hasReturnPlan) ...[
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
  });

  final String name;
  final Money principal;
  final DateTime investmentDate;
  final Money? expectedReturn;
  final DateTime? returnDate;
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
  final result = await showDialog<_CreditCardDraft>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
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
                          onChanged: (value) => statementDay = value,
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
                          onChanged: (value) => paymentDay = value,
                        ),
                      ),
                    ],
                  ),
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
  });

  final String name;
  final Money expectedBill;
  final int statementDay;
  final int paymentDay;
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
  'investment_return_updated' => '更新投资回流',
  'investment_return_recorded' => '记录投资到账',
  'balance_adjusted' => '余额校准',
  'rule_generated' => '周期规则生成',
  _ => action,
};
