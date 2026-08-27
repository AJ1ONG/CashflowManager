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
    expect(find.text('可投入资金'), findsOneWidget);
    expect(find.byKey(const ValueKey('cash-balance-chart')), findsOneWidget);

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

    final returnSummary = tester.widget<Text>(
      find.byKey(const ValueKey('cash-chart-return-summary')),
    );
    expect(returnSummary.data, contains('13 天内需回流 ¥8000.00'));
    final chart = find.byKey(const ValueKey('cash-balance-chart'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getTopLeft(chart));
    await mouse.moveTo(tester.getCenter(chart));
    await tester.pump();

    expect(find.byKey(const ValueKey('cash-chart-tooltip')), findsOneWidget);
    expect(find.textContaining('2026-'), findsWidgets);
    expect(find.textContaining('¥'), findsWidgets);
    await mouse.removePointer();
    await tester.pump();
    expect(find.byKey(const ValueKey('cash-chart-tooltip')), findsNothing);

    await tester.tapAt(tester.getCenter(chart));
    await tester.pump();
    expect(find.byKey(const ValueKey('cash-chart-tooltip')), findsOneWidget);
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
