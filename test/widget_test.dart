import 'dart:ui';

import 'package:cashflow_manager/application/cashflow_service.dart';
import 'package:cashflow_manager/data/database/app_database.dart';
import 'package:cashflow_manager/data/repositories/cashflow_repository.dart';
import 'package:cashflow_manager/domain/models.dart';
import 'package:cashflow_manager/presentation/cashflow_app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase database;
  late CashflowService service;

  setUp(() {
    database = AppDatabase.inMemory();
    final repository = CashflowRepository(database);
    service = CashflowService(repository);
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    service.createEvent(
      CashFlowEvent(
        id: 'salary',
        name: '九月工资',
        effectiveDate: DateTime.utc(2026, 9, 15),
        expectedAmount: const Money(2500000),
      ),
    );
  });

  tearDown(() => database.close());

  testWidgets('desktop navigation renders dashboard and confirms an event', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('当前现金'), findsOneWidget);
    expect(find.text('无需回流可投入资金'), findsOneWidget);
    expect(find.text('预留后可投入资金'), findsOneWidget);
    expect(find.byKey(const ValueKey('cash-balance-chart')), findsOneWidget);
    expect(find.text('预计余额'), findsOneWidget);
    expect(find.text('回流节点'), findsOneWidget);
    expect(find.text('现金事件'), findsOneWidget);
    expect(find.text('当前选择'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.timeline_outlined));
    await tester.pumpAndSettle();
    expect(find.text('九月工资'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('confirm-salary')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('money-input')),
      '24800.00',
    );
    await tester.tap(find.byKey(const ValueKey('save-money')));
    await tester.pumpAndSettle();

    expect(find.text('已确认'), findsOneWidget);
    expect(service.events.single.confirmedAmount, const Money(2480000));

    await tester.tap(find.byKey(const ValueKey('settle-salary')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('money-input')),
      '24500.00',
    );
    await tester.tap(find.byKey(const ValueKey('save-money')));
    await tester.pumpAndSettle();

    expect(find.text('已结算'), findsOneWidget);
    expect(service.currentCash, const Money(7450000));
  });

  testWidgets('refresh advances the app date without restarting', (
    tester,
  ) async {
    var currentTime = DateTime.utc(2026, 8, 19, 23, 50);
    service.createEvent(
      CashFlowEvent(
        id: 'tomorrow-payment',
        name: '明日付款',
        effectiveDate: DateTime.utc(2026, 8, 20),
        expectedAmount: const Money(-100000),
      ),
    );
    await tester.pumpWidget(
      CashflowApp(service: service, nowProvider: () => currentTime),
    );

    expect(find.textContaining('截至 2026-11-17'), findsOneWidget);
    expect(find.text('待处理事项'), findsNothing);

    currentTime = DateTime.utc(2026, 8, 20, 0, 5);
    await tester.tap(find.byKey(const ValueKey('refresh-data')));
    await tester.pumpAndSettle();

    expect(find.textContaining('截至 2026-11-18'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('待处理事项'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('待处理事项'), findsOneWidget);
    expect(find.textContaining('待确认 明日付款'), findsOneWidget);
  });

  testWidgets('dashboard reserves and groups daily investment cash', (
    tester,
  ) async {
    service.createInvestment(
      Investment(
        id: 'daily-reserve',
        name: '每日定投',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 8, 19),
        frequency: InvestmentFrequency.daily,
        reserveDays: 14,
      ),
      through: DateTime.utc(2026, 8, 19),
    );

    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    expect(find.text('预留后可投入资金'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-temporary-value')))
          .data,
      '¥36000.00',
    );
    expect(find.textContaining('已预留定投 ¥14000.00'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.textContaining('下一节点 ·')).data,
      '下一节点 · 2026-09-02',
    );
  });

  testWidgets('cash chart shows exact date and balance on mouse hover', (
    tester,
  ) async {
    service.createEvent(
      CashFlowEvent(
        id: 'rent',
        name: '九月房租',
        effectiveDate: DateTime.utc(2026, 9, 1),
        expectedAmount: const Money(-800000),
      ),
    );
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    expect(find.text('可投入 13 天 · 2026-09-01 前需回流 ¥8000.00'), findsOneWidget);
    expect(find.byKey(const ValueKey('cash-chart-minimum')), findsOneWidget);
    expect(find.text('近期现金事件'), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-cash-value')))
          .data,
      '¥50000.00',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-no-return-value')))
          .data,
      '¥42000.00',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-temporary-value')))
          .data,
      '¥50000.00',
    );
    final chart = find.byKey(const ValueKey('cash-balance-chart'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getTopLeft(chart));
    await mouse.moveTo(tester.getCenter(chart));
    await tester.pump();

    expect(find.byKey(const ValueKey('cash-chart-tooltip')), findsOneWidget);
    expect(find.textContaining('2026-'), findsWidgets);
    expect(find.textContaining('¥'), findsWidgets);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-cash-value')))
          .data,
      '¥67000.00',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-no-return-value')))
          .data,
      '¥67000.00',
    );
    expect(find.text('若在选中日期投入全部预计现金：至 2026-11-17 无需回流'), findsOneWidget);
    await mouse.removePointer();
    await tester.pump();
    expect(find.byKey(const ValueKey('cash-chart-tooltip')), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-cash-value')))
          .data,
      '¥50000.00',
    );

    await tester.tapAt(tester.getCenter(chart));
    await tester.pump();
    expect(find.byKey(const ValueKey('cash-chart-tooltip')), findsOneWidget);
  });

  testWidgets('cash chart tooltip groups investment flows by direction', (
    tester,
  ) async {
    for (final plan in [
      Investment(
        id: 'plan-a',
        name: '定投甲',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 9, 1),
        frequency: InvestmentFrequency.monthly,
      ),
      Investment(
        id: 'plan-b',
        name: '定投乙',
        principal: const Money(200000),
        investmentDate: DateTime.utc(2026, 9, 1),
        frequency: InvestmentFrequency.monthly,
      ),
    ]) {
      service.createInvestment(plan, through: DateTime.utc(2026, 9, 1));
    }
    service
      ..createInvestment(
        Investment(
          id: 'return-a',
          name: '回流甲',
          principal: const Money(10000),
          investmentDate: DateTime.utc(2026, 8, 19),
          expectedReturn: const Money(120000),
          expectedReturnDate: DateTime.utc(2026, 9, 1),
        ),
      )
      ..createInvestment(
        Investment(
          id: 'return-b',
          name: '回流乙',
          principal: const Money(10000),
          investmentDate: DateTime.utc(2026, 8, 19),
          expectedReturn: const Money(80000),
          expectedReturnDate: DateTime.utc(2026, 9, 1),
        ),
      )
      ..createEvent(
        CashFlowEvent(
          id: 'same-day-salary',
          name: '工资',
          effectiveDate: DateTime.utc(2026, 9, 1),
          expectedAmount: const Money(500000),
        ),
      )
      ..createEvent(
        CashFlowEvent(
          id: 'same-day-rent',
          name: '房租',
          effectiveDate: DateTime.utc(2026, 9, 1),
          expectedAmount: const Money(-100000),
        ),
      );
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    final chart = find.byKey(const ValueKey('cash-balance-chart'));
    final chartRect = tester.getRect(chart);
    const targetIndex = 13;
    const pointCount = 91;
    final target = Offset(
      chartRect.left +
          76 +
          (chartRect.width - 88) * targetIndex / (pointCount - 1),
      chartRect.top + 120,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getTopLeft(chart));
    await mouse.moveTo(target);
    await tester.pump();

    final tooltip = find.byKey(const ValueKey('cash-chart-tooltip'));
    expect(
      find.descendant(of: tooltip, matching: find.text('投资变化')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tooltip, matching: find.text('投入合计  -¥3000.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tooltip, matching: find.text('回流合计  +¥2000.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tooltip, matching: find.text('现金事件')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tooltip, matching: find.text('工资  +¥5000.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tooltip, matching: find.text('房租  -¥1000.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tooltip, matching: find.textContaining('定投甲')),
      findsNothing,
    );
    await mouse.removePointer();
  });

  testWidgets('selected September 18 deployment requires October return', (
    tester,
  ) async {
    service
      ..createEvent(
        CashFlowEvent(
          id: 'housing-fund',
          name: '住房公积金',
          effectiveDate: DateTime.utc(2026, 9, 25),
          expectedAmount: const Money(400000),
        ),
      )
      ..createEvent(
        CashFlowEvent(
          id: 'card-payment',
          name: '信用卡还款',
          effectiveDate: DateTime.utc(2026, 10, 10),
          expectedAmount: const Money(-1200000),
        ),
      );
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    final chart = find.byKey(const ValueKey('cash-balance-chart'));
    final size = tester.getSize(chart);
    final chartTopLeft = tester.getTopLeft(chart);
    final september18X = 76 + (size.width - 88) * 30 / 90;
    await tester.tapAt(chartTopLeft + Offset(september18X, size.height / 2));
    await tester.pump();

    expect(find.text('2026-09-18'), findsWidgets);
    expect(find.text('若在选中日期投入全部预计现金：22 天内需回流 ¥8000.00'), findsOneWidget);
    expect(find.textContaining('截至节点累计'), findsNothing);
    expect(find.text('可投入 22 天 · 2026-10-10 前需回流 ¥8000.00'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-no-return-value')))
          .data,
      '¥67000.00',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('overview-temporary-value')))
          .data,
      '¥75000.00',
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('2026-09-18 起的资金回流计划'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('return-node-2026-10-10')),
      findsOneWidget,
    );
  });

  testWidgets('return plan lists every remaining liquidity node', (
    tester,
  ) async {
    service
      ..createEvent(
        CashFlowEvent(
          id: 'rent',
          name: '房租',
          effectiveDate: DateTime.utc(2026, 9, 1),
          expectedAmount: const Money(-800000),
        ),
      )
      ..createEvent(
        CashFlowEvent(
          id: 'card-payment',
          name: '信用卡还款',
          effectiveDate: DateTime.utc(2026, 9, 10),
          expectedAmount: const Money(-700000),
        ),
      );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('return-node-2026-09-01')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('return-node-2026-09-10')),
      findsOneWidget,
    );
    expect(find.text('下一节点 · 2026-09-01'), findsOneWidget);
    expect(find.text('需准备现金 ¥8000.00'), findsOneWidget);
    expect(find.text('需准备现金增加至 ¥15000.00'), findsOneWidget);
    expect(find.text('本节点新增'), findsOneWidget);
    expect(find.text('¥7000.00'), findsOneWidget);
  });

  testWidgets('overdue card reminder can be confirmed from dashboard', (
    tester,
  ) async {
    final event = service.addCreditCard(
      CreditCard(
        id: 'main-card',
        name: '招商银行信用卡',
        statementDay: 22,
        paymentDay: 10,
        defaultExpectedBill: const Money(1200000),
      ),
      from: DateTime.utc(2026, 8, 31),
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 31)),
    );

    final resolve = find.byKey(
      ValueKey('resolve-reminder-${event.id}-action-reminder'),
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -1400));
    await tester.pumpAndSettle();
    expect(find.text('待处理事项'), findsOneWidget);
    expect(find.textContaining('已逾期 9 天'), findsOneWidget);
    await tester.tap(resolve);
    await tester.pumpAndSettle();
    expect(find.text('确认信用卡账单金额'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('money-input')),
      '12345.67',
    );
    await tester.tap(find.byKey(const ValueKey('save-money')));
    await tester.pumpAndSettle();

    expect(service.eventById(event.id)!.confirmedAmount, const Money(-1234567));
    expect(find.text('待处理事项'), findsNothing);
  });

  testWidgets('estimated card payment appears in chart change reasons', (
    tester,
  ) async {
    final event = service.addCreditCard(
      CreditCard(
        id: 'main-card',
        name: '主卡',
        statementDay: 18,
        paymentDay: 5,
        defaultExpectedBill: const Money(800000),
      ),
      from: DateTime.utc(2026, 8, 19),
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    final expansion = find.byKey(const ValueKey('cash-change-expansion'));
    await tester.scrollUntilVisible(
      expansion,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    await tester.tap(expansion);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('cash-change-${event.id}')), findsOneWidget);
    expect(find.textContaining('主卡 还款 · 预估'), findsWidgets);
    expect(find.text('-¥8000.00'), findsWidgets);
    final analysis = service.analyze(
      from: DateTime.utc(2026, 8, 19),
      through: DateTime.utc(2026, 11, 17),
    );
    final eventIndex = analysis.forecast.points.indexWhere(
      (point) => point.date == event.effectiveDate,
    );
    expect(
      analysis.forecast.points[eventIndex - 1].balance -
          analysis.forecast.points[eventIndex].balance,
      const Money(800000),
    );
  });

  testWidgets(
    'chart backfills October 10 card estimate after prior settlement',
    (tester) async {
      service.repository
        ..saveCreditCard(
          CreditCard(
            id: 'cmb-card',
            name: '招商银行信用卡',
            statementDay: 22,
            paymentDay: 10,
            defaultExpectedBill: const Money(1200000),
          ),
        )
        ..saveEvent(
          CashFlowEvent(
            id: 'cmb-card-20260910',
            name: '招商银行信用卡 还款',
            effectiveDate: DateTime.utc(2026, 9, 10),
            expectedAmount: const Money(-1200000),
            actualAmount: const Money(-1800000),
          ),
          action: 'settled',
        );
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        CashflowApp(service: service, now: DateTime.utc(2026, 8, 27)),
      );

      final expansion = find.byKey(const ValueKey('cash-change-expansion'));
      await tester.scrollUntilVisible(
        expansion,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -120));
      await tester.pumpAndSettle();
      await tester.tap(expansion);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('cash-change-cmb-card-20261010')),
        findsOneWidget,
      );
      expect(
        find.textContaining('2026-10-10 · 招商银行信用卡 还款 · 预估'),
        findsOneWidget,
      );
      expect(find.text('-¥12000.00'), findsWidgets);
      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 27),
        through: DateTime.utc(2026, 11, 25),
      );
      final octoberIndex = analysis.forecast.points.indexWhere(
        (point) => point.date == DateTime.utc(2026, 10, 10),
      );
      expect(
        analysis.forecast.points[octoberIndex - 1].balance -
            analysis.forecast.points[octoberIndex].balance,
        const Money(1200000),
      );
    },
  );

  testWidgets('periodic income can be edited from settings', (tester) async {
    service.scheduleIncome(
      IncomeSource(
        id: 'monthly-salary',
        name: '工资',
        expectedAmount: const Money(2500000),
        startDate: DateTime.utc(2026, 9, 15),
        frequency: RecurrenceFrequency.monthly,
      ),
      through: DateTime.utc(2027, 8, 19),
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edit-income-monthly-salary')));
    await tester.pumpAndSettle();
    expect(find.text('编辑周期收入'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('income-name')), '调整后工资');
    await tester.enterText(
      find.byKey(const ValueKey('income-amount')),
      '26000',
    );
    await tester.tap(find.byKey(const ValueKey('save-income')));
    await tester.pumpAndSettle();

    expect(service.incomeSources.single.name, '调整后工资');
    expect(service.incomeSources.single.expectedAmount, const Money(2600000));
  });

  testWidgets('credit card can be edited from settings', (tester) async {
    service.addCreditCard(
      CreditCard(
        id: 'main-card',
        name: '主卡',
        statementDay: 18,
        paymentDay: 5,
        defaultExpectedBill: const Money(800000),
      ),
      from: DateTime.utc(2026, 8, 19),
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('edit-card-main-card')),
      300,
    );
    await tester.tap(find.byKey(const ValueKey('edit-card-main-card')));
    await tester.pumpAndSettle();
    expect(find.text('编辑信用卡'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('card-name')), '旅行卡');
    await tester.enterText(
      find.byKey(const ValueKey('card-expected-bill')),
      '9000',
    );
    await tester.tap(find.byKey(const ValueKey('save-card')));
    await tester.pumpAndSettle();

    expect(service.creditCards.single.name, '旅行卡');
    expect(service.creditCards.single.defaultExpectedBill, const Money(900000));
  });

  testWidgets('income and card can be deleted from settings', (tester) async {
    service.scheduleIncome(
      IncomeSource(
        id: 'monthly-salary',
        name: '工资',
        expectedAmount: const Money(2500000),
        startDate: DateTime.utc(2026, 9, 15),
        frequency: RecurrenceFrequency.monthly,
      ),
      through: DateTime.utc(2027, 8, 19),
    );
    service.addCreditCard(
      CreditCard(
        id: 'main-card',
        name: '主卡',
        statementDay: 18,
        paymentDay: 5,
        defaultExpectedBill: const Money(800000),
      ),
      from: DateTime.utc(2026, 8, 19),
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('delete-income-monthly-salary')),
    );
    await tester.pumpAndSettle();
    expect(find.text('删除周期收入？'), findsOneWidget);
    expect(find.textContaining('已确认、已结算和历史记录会保留'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-delete-income')));
    await tester.pumpAndSettle();
    expect(service.incomeSources, isEmpty);

    final deleteCard = find.byKey(const ValueKey('delete-card-main-card'));
    await tester.scrollUntilVisible(deleteCard, 300);
    await tester.tap(deleteCard);
    await tester.pumpAndSettle();
    expect(find.text('删除信用卡？'), findsOneWidget);
    expect(find.textContaining('当前已出账账单'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-delete-card')));
    await tester.pumpAndSettle();

    expect(service.creditCards, isEmpty);
    expect(find.text('尚未设置信用卡。'), findsOneWidget);
  });

  testWidgets('card setup confirms and settles the current statement', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 27)),
    );

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('添加信用卡'), 300);
    await tester.tap(find.text('添加信用卡'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('card-name')), '招商银行信用卡');
    await tester.enterText(
      find.byKey(const ValueKey('card-expected-bill')),
      '12000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('card-statement-day')),
      '22',
    );
    await tester.enterText(
      find.byKey(const ValueKey('card-payment-day')),
      '10',
    );
    await tester.pump();

    expect(find.text('确认当前账期'), findsOneWidget);
    expect(find.textContaining('2026-08-22 已出账'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('card-current-bill')),
      '12345.67',
    );
    await tester.tap(find.byKey(const ValueKey('card-current-paid')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已经还款（立即更新当前现金）').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-card')));
    await tester.pumpAndSettle();

    final cardEvent = service.events.firstWhere(
      (event) => event.name == '招商银行信用卡 还款',
    );
    expect(cardEvent.effectiveDate, DateTime.utc(2026, 9, 10));
    expect(cardEvent.status, CashFlowStatus.settled);
    expect(cardEvent.actualAmount, const Money(-1234567));
    expect(service.currentCash, const Money(3765433));
  });

  testWidgets('settled card payment can be corrected from settings', (
    tester,
  ) async {
    final event = service.addCreditCard(
      CreditCard(
        id: 'main-card',
        name: '主卡',
        statementDay: 18,
        paymentDay: 5,
        defaultExpectedBill: const Money(800000),
      ),
      from: DateTime.utc(2026, 8, 19),
    );
    service.confirmCreditCardBill(event.id, const Money(805000));
    service.settleCreditCardPayment(event.id, const Money(805000));
    expect(service.currentCash, const Money(4195000));
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    final correction = find.byKey(const ValueKey('correct-card-main-card'));
    await tester.scrollUntilVisible(correction, 300);
    await tester.tap(correction);
    await tester.pumpAndSettle();
    expect(find.text('修正最近已结算账单'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('money-input')), '9000');
    await tester.tap(find.byKey(const ValueKey('save-money')));
    await tester.pumpAndSettle();

    expect(service.currentCash, const Money(4100000));
    expect(
      service.latestSettledCreditCardPayment('main-card')!.actualAmount,
      const Money(-900000),
    );
  });

  testWidgets('timeline defaults to one month around today and expands', (
    tester,
  ) async {
    service.createEvent(
      CashFlowEvent(
        id: 'november-bonus',
        name: '十一月奖金',
        effectiveDate: DateTime.utc(2026, 11, 1),
        expectedAmount: const Money(1000000),
      ),
    );
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.timeline_outlined));
    await tester.pumpAndSettle();
    expect(find.text('前后 1 个月'), findsOneWidget);
    expect(find.text('十一月奖金'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('timeline-range')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('前后 3 个月').last);
    await tester.pumpAndSettle();

    expect(find.text('十一月奖金'), findsOneWidget);
  });

  testWidgets('settled event stays visible and can be edited', (tester) async {
    service.createEvent(
      CashFlowEvent(
        id: 'august-bonus',
        name: '八月奖金',
        effectiveDate: DateTime.utc(2026, 8, 10),
        expectedAmount: const Money(1000000),
      ),
    );
    service.confirmEvent('august-bonus', const Money(980000));
    service.settleEvent('august-bonus', const Money(970000));
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.timeline_outlined));
    await tester.pumpAndSettle();

    expect(find.text('确认与结算有什么区别？'), findsOneWidget);
    expect(find.text('八月奖金'), findsOneWidget);
    expect(find.text('已结算'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-event-august-bonus')));
    await tester.pumpAndSettle();
    expect(find.text('编辑现金事件'), findsOneWidget);
    expect(find.text('本次修改实际金额，保留原预估和确认'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('event-name')), '修正后八月奖金');
    await tester.enterText(find.byKey(const ValueKey('event-amount')), '9750');
    await tester.tap(find.byKey(const ValueKey('save-event')));
    await tester.pumpAndSettle();

    final edited = service.events.firstWhere(
      (event) => event.id == 'august-bonus',
    );
    expect(edited.status, CashFlowStatus.settled);
    expect(edited.name, '修正后八月奖金');
    expect(edited.actualAmount, const Money(975000));
    expect(service.revisionsForEvent('august-bonus'), hasLength(4));

    await tester.tap(find.byKey(const ValueKey('timeline-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('待处理').last);
    await tester.pumpAndSettle();
    expect(find.text('修正后八月奖金'), findsNothing);
  });

  testWidgets('legacy settlement can be applied to current cash once', (
    tester,
  ) async {
    service.repository.saveEvent(
      CashFlowEvent(
        id: 'legacy-card',
        name: '旧信用卡还款',
        effectiveDate: DateTime.utc(2026, 8, 18),
        expectedAmount: const Money(-800000),
        actualAmount: const Money(-805000),
      ),
      action: 'credit_card_settled',
    );
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.timeline_outlined));
    await tester.pumpAndSettle();
    final postButton = find.byKey(const ValueKey('post-cash-legacy-card'));
    expect(postButton, findsOneWidget);

    await tester.tap(postButton);
    await tester.pumpAndSettle();
    expect(find.text('计入当前现金？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-post-cash')));
    await tester.pumpAndSettle();

    expect(service.currentCash, const Money(4195000));
    expect(postButton, findsNothing);

    await tester.tap(find.byKey(const ValueKey('edit-event-legacy-card')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('event-amount')), '-9000');
    await tester.tap(find.byKey(const ValueKey('save-event')));
    await tester.pumpAndSettle();

    expect(service.currentCash, const Money(4100000));
    expect(
      service.repository.cashPostingForEvent('legacy-card')!.amount,
      const Money(-900000),
    );
  });

  testWidgets('legacy balance adjustment name is shown in Chinese', (
    tester,
  ) async {
    service.repository.saveEvent(
      CashFlowEvent(
        id: 'legacy-balance-adjustment',
        name: 'Balance adjustment',
        effectiveDate: DateTime.utc(2026, 8, 19),
        expectedAmount: const Money(-200000),
      ),
      action: 'balance_adjusted',
    );
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.timeline_outlined));
    await tester.pumpAndSettle();

    expect(find.text('现金余额调整'), findsOneWidget);
    expect(find.text('Balance adjustment'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('edit-event-legacy-balance-adjustment')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-event')));
    await tester.pumpAndSettle();

    expect(
      service.repository.eventById('legacy-balance-adjustment')!.name,
      '现金余额调整',
    );
  });

  testWidgets('confirmed event can be corrected while keeping history', (
    tester,
  ) async {
    service.confirmEvent('salary', const Money(2480000));
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.timeline_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('revert-salary')));
    await tester.pumpAndSettle();
    expect(find.text('更正事件状态'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-revert-status')));
    await tester.pumpAndSettle();

    expect(service.events.single.status, CashFlowStatus.estimated);
    expect(service.revisionsForEvent('salary'), hasLength(3));
  });

  testWidgets('investment can be saved without a return plan', (tester) async {
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.savings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增投资'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('investment-name')),
      '长期指数基金',
    );
    await tester.enterText(
      find.byKey(const ValueKey('investment-principal')),
      '30000',
    );
    await tester.tap(find.byKey(const ValueKey('save-investment')));
    await tester.pumpAndSettle();

    expect(find.text('未安排回流'), findsOneWidget);
    expect(service.investments.single.hasReturnPlan, isFalse);
  });

  testWidgets('investment contribution confirms and settles in one action', (
    tester,
  ) async {
    service.createInvestment(
      Investment(
        id: 'one-step-plan',
        name: '一步定投',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 8, 19),
        frequency: InvestmentFrequency.monthly,
      ),
      through: DateTime.utc(2026, 8, 19),
    );
    const eventId = 'one-step-plan-contribution-20260819';
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.timeline_outlined));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('complete-investment-$eventId')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('confirm-$eventId')), findsNothing);
    expect(find.byKey(const ValueKey('settle-$eventId')), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('complete-investment-$eventId')),
    );
    await tester.pumpAndSettle();
    expect(find.text('确认实际投资金额'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('money-input')), '800');
    await tester.tap(find.byKey(const ValueKey('save-money')));
    await tester.pumpAndSettle();

    expect(service.eventById(eventId)!.status, CashFlowStatus.settled);
    expect(service.eventById(eventId)!.actualAmount, const Money(-80000));
    expect(service.currentCash, const Money(4920000));
  });

  testWidgets('daily trading-day investment plan can be configured', (
    tester,
  ) async {
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.savings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增投资'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('investment-name')),
      '每日指数基金',
    );
    await tester.tap(find.byKey(const ValueKey('investment-recurring-plan')));
    await tester.pumpAndSettle();
    expect(find.text('不设置结束日期时，计划将持续定投，直到你手动停止。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('investment-principal')),
      '1000',
    );
    await tester.tap(find.byKey(const ValueKey('investment-frequency')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每日').last);
    await tester.pumpAndSettle();
    expect(find.text('仅在中国交易日定投'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('investment-trading-days-only')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(
      find.byKey(const ValueKey('investment-trading-days-only')),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('investment-reserve-period')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.byKey(const ValueKey('investment-reserve-period')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 个月').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('investment-auto-confirm')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.byKey(const ValueKey('investment-auto-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('定投频率'), findsOneWidget);
    expect(find.text('每期投入金额'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('save-investment')));
    await tester.pumpAndSettle();

    expect(find.text('定投计划'), findsOneWidget);
    expect(find.text('每日（仅中国交易日）'), findsOneWidget);
    expect(find.text('每期金额'), findsOneWidget);
    expect(service.investments.single.frequency, InvestmentFrequency.daily);
    expect(service.investments.single.tradingDaysOnly, isTrue);
    expect(service.investments.single.reserveDays, 30);
    expect(service.investments.single.autoConfirm, isTrue);
    expect(service.investments.single.principal, const Money(100000));
    expect(service.currentCash, const Money(4900000));
    final contributions = service.events
        .where((event) => event.id.contains('-contribution-'))
        .toList(growable: false);
    expect(contributions.first.status, CashFlowStatus.settled);
    expect(
      contributions
          .skip(1)
          .every((event) => event.status == CashFlowStatus.estimated),
      isTrue,
    );
  });

  testWidgets('recurring investment plan can be edited', (tester) async {
    service.createInvestment(
      Investment(
        id: 'editable-plan',
        name: '原定投计划',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 8, 19),
        frequency: InvestmentFrequency.monthly,
      ),
      through: DateTime.utc(2026, 10, 19),
    );
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.savings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('edit-investment-plan-editable-plan')),
    );
    await tester.pumpAndSettle();

    expect(find.text('修改定投计划'), findsOneWidget);
    expect(find.text('修改会从指定日期生效；过去已结算金额的差额会同步修正当前现金。'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('investment-change-date')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('investment-name')),
      '修改后定投',
    );
    await tester.enterText(
      find.byKey(const ValueKey('investment-principal')),
      '2000',
    );
    await tester.tap(find.byKey(const ValueKey('investment-frequency')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每周').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-investment')));
    await tester.pumpAndSettle();

    final updated = service.investments.single;
    expect(updated.name, '修改后定投');
    expect(updated.principal, const Money(200000));
    expect(updated.frequency, InvestmentFrequency.weekly);
    expect(find.text('修改后定投'), findsOneWidget);
    expect(find.text('每周'), findsOneWidget);
  });

  testWidgets('recurring investment plan can be stopped', (tester) async {
    service.createInvestment(
      Investment(
        id: 'stoppable-plan',
        name: '可停止定投',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 8, 19),
        frequency: InvestmentFrequency.monthly,
      ),
      through: DateTime.utc(2026, 10, 19),
    );
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.savings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('stop-investment-plan-stoppable-plan')),
    );
    await tester.pumpAndSettle();

    expect(find.text('停止定投计划？'), findsOneWidget);
    expect(find.textContaining('今天起尚未确认的预估期次'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('confirm-stop-investment-plan')),
    );
    await tester.pumpAndSettle();

    expect(service.investments.single.isActive, isFalse);
    expect(
      service.events.where(
        (event) => event.id.startsWith('stoppable-plan-contribution-'),
      ),
      isEmpty,
    );
    expect(find.text('已停止'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('stop-investment-plan-stoppable-plan')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('edit-investment-plan-stoppable-plan')),
      findsNothing,
    );
  });

  testWidgets('all data reset requires typed confirmation', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('reset-all-data')),
      300,
    );
    await tester.tap(find.byKey(const ValueKey('reset-all-data')));
    await tester.pumpAndSettle();

    final confirmButton = find.byKey(const ValueKey('confirm-reset-all-data'));
    expect(find.text('初始化所有数据？'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('reset-confirmation-input')),
      '初始化',
    );
    await tester.pump();
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNotNull);
    await tester.tap(confirmButton);
    await tester.pumpAndSettle();

    expect(service.currentCash, Money.zero);
    expect(service.events, isEmpty);
    expect(find.text('所有数据已初始化。'), findsOneWidget);
    expect(find.text('尚未设置周期收入。'), findsOneWidget);
  });

  testWidgets('narrow window uses bottom navigation without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      CashflowApp(service: service, now: DateTime.utc(2026, 8, 19)),
    );

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
