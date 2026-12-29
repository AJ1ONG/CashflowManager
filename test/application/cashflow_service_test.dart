import 'package:cashflow_manager/application/cashflow_service.dart';
import 'package:cashflow_manager/data/database/app_database.dart';
import 'package:cashflow_manager/data/repositories/cashflow_repository.dart';
import 'package:cashflow_manager/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase database;
  late CashflowRepository repository;
  late CashflowService service;

  setUp(() {
    database = AppDatabase.inMemory();
    repository = CashflowRepository(database);
    service = CashflowService(repository);
  });
  tearDown(() => database.close());

  test(
    'rules materialize idempotently without regressing confirmed events',
    () {
      final rule = CashFlowRule(
        id: 'salary',
        name: 'Salary',
        amount: const Money(2500000),
        startDate: DateTime.utc(2026, 9, 15),
        frequency: RecurrenceFrequency.monthly,
      );
      service.materializeRule(rule, through: DateTime.utc(2026, 10, 31));
      service.confirmEvent('salary-20260915', const Money(2480000));
      service.materializeRule(rule, through: DateTime.utc(2026, 10, 31));

      expect(repository.events, hasLength(2));
      expect(
        repository.eventById('salary-20260915')!.status,
        CashFlowStatus.confirmed,
      );
      expect(repository.revisionsForEvent('salary-20260915'), hasLength(2));
    },
  );

  test('editing income rebuilds only future estimated events', () {
    service.scheduleIncome(
      IncomeSource(
        id: 'salary',
        name: 'Salary',
        expectedAmount: const Money(2500000),
        startDate: DateTime.utc(2026, 8, 15),
        frequency: RecurrenceFrequency.monthly,
      ),
      through: DateTime.utc(2026, 11, 30),
    );
    service.confirmEvent('salary-20260915', const Money(2480000));

    service.updateIncome(
      IncomeSource(
        id: 'salary',
        name: 'Updated salary',
        expectedAmount: const Money(2600000),
        startDate: DateTime.utc(2026, 8, 15),
        frequency: RecurrenceFrequency.monthly,
      ),
      from: DateTime.utc(2026, 9, 1),
      through: DateTime.utc(2026, 11, 30),
    );

    expect(repository.eventById('salary-20260815')!.name, 'Salary');
    expect(
      repository.eventById('salary-20260915')!.confirmedAmount,
      const Money(2480000),
    );
    expect(repository.eventById('salary-20261015')!.name, 'Updated salary');
    expect(
      repository.eventById('salary-20261015')!.expectedAmount,
      const Money(2600000),
    );
    expect(repository.revisionsForEvent('salary-20261015'), hasLength(2));
    expect(repository.incomeSources.single.name, 'Updated salary');
  });

  test('deleting income removes only future estimated occurrences', () {
    service.scheduleIncome(
      IncomeSource(
        id: 'salary',
        name: 'Salary',
        expectedAmount: const Money(2500000),
        startDate: DateTime.utc(2026, 8, 15),
        frequency: RecurrenceFrequency.monthly,
      ),
      through: DateTime.utc(2026, 11, 30),
    );
    service.confirmEvent('salary-20260915', const Money(2480000));

    service.deleteIncome('salary', from: DateTime.utc(2026, 9, 1));

    expect(repository.incomeSources, isEmpty);
    expect(repository.eventById('salary-20260815'), isNotNull);
    expect(
      repository.eventById('salary-20260915')!.status,
      CashFlowStatus.confirmed,
    );
    expect(repository.eventById('salary-20261015'), isNull);
    expect(repository.eventById('salary-20261115'), isNull);
    expect(repository.revisionsForEvent('salary-20261015'), hasLength(1));
    expect(
      repository.reminders.any(
        (reminder) => reminder.relatedId == 'salary-20261015',
      ),
      isFalse,
    );
  });

  test(
    'credit card moves from estimate to confirmed to settled with reminder',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      final event = service.scheduleCreditCardStatement(
        CreditCard(
          id: 'card',
          name: 'Main card',
          statementDay: 18,
          paymentDay: 5,
          defaultExpectedBill: const Money(800000),
        ),
        DateTime.utc(2026, 8, 18),
      );

      expect(event.effectiveDate, DateTime.utc(2026, 9, 5));
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 8, 18));
      service.confirmCreditCardBill(event.id, const Money(873262));
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 9, 5));
      service.scheduleCreditCardStatement(
        repository.creditCards.single,
        DateTime.utc(2026, 8, 18),
      );
      expect(repository.eventById(event.id)!.status, CashFlowStatus.confirmed);
      service.settleCreditCardPayment(event.id, const Money(872900));
      expect(repository.reminders, isEmpty);
      expect(service.currentCash, const Money(4127100));
      expect(
        repository.cashPostingForEvent(event.id)!.amount,
        const Money(-872900),
      );
      expect(
        () => service.settleCreditCardPayment(event.id, const Money(872900)),
        throwsStateError,
      );
      expect(service.currentCash, const Money(4127100));

      final saved = repository.eventById(event.id)!;
      expect(saved.expectedAmount, const Money(-800000));
      expect(saved.confirmedAmount, const Money(-873262));
      expect(saved.actualAmount, const Money(-872900));
      expect(
        repository.revisionsForEvent(event.id).map((item) => item.action),
        [
          'credit_card_estimated',
          'credit_card_confirmed',
          'credit_card_settled',
        ],
      );
    },
  );

  test('due reminders discard orphaned and settled reminder rows', () {
    repository
      ..saveEvent(
        CashFlowEvent(
          id: 'due-event',
          name: 'Due event',
          effectiveDate: DateTime.utc(2026, 8, 30),
          expectedAmount: const Money(100000),
        ),
        action: 'manual_created',
      )
      ..saveEvent(
        CashFlowEvent(
          id: 'future-event',
          name: 'Future event',
          effectiveDate: DateTime.utc(2026, 9, 5),
          expectedAmount: const Money(100000),
        ),
        action: 'manual_created',
      )
      ..saveEvent(
        CashFlowEvent(
          id: 'settled-event',
          name: 'Settled event',
          effectiveDate: DateTime.utc(2026, 8, 29),
          expectedAmount: const Money(100000),
          actualAmount: const Money(100000),
        ),
        action: 'settled',
      );
    for (final (id, relatedId, dueDate) in [
      ('due-reminder', 'due-event', DateTime.utc(2026, 8, 30)),
      ('future-reminder', 'future-event', DateTime.utc(2026, 9, 5)),
      ('settled-reminder', 'settled-event', DateTime.utc(2026, 8, 29)),
      ('orphan-reminder', 'missing-event', DateTime.utc(2026, 8, 28)),
    ]) {
      repository.saveReminder(
        Reminder(id: id, title: id, dueDate: dueDate, relatedId: relatedId),
      );
    }

    final due = service.dueReminders(DateTime.utc(2026, 8, 31));

    expect(due.map((reminder) => reminder.id), ['due-reminder']);
    expect(repository.reminders.map((reminder) => reminder.id), [
      'due-reminder',
      'future-reminder',
    ]);
  });

  test('adding a card confirms the current statement awaiting payment', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    final event = service.addCreditCard(
      CreditCard(
        id: 'card',
        name: 'Main card',
        statementDay: 18,
        paymentDay: 5,
        defaultExpectedBill: const Money(800000),
      ),
      from: DateTime.utc(2026, 8, 19),
      currentBillAmount: const Money(873262),
      currentBillPaid: false,
    );

    expect(event.effectiveDate, DateTime.utc(2026, 9, 5));
    expect(event.status, CashFlowStatus.confirmed);
    expect(event.confirmedAmount, const Money(-873262));
    expect(service.currentCash, const Money(5000000));
    expect(repository.reminders.single.dueDate, DateTime.utc(2026, 9, 5));
    final analysis = service.analyze(
      from: DateTime.utc(2026, 8, 19),
      through: DateTime.utc(2026, 10, 10),
    );
    expect(
      analysis.forecast.points
          .firstWhere((point) => point.date == event.effectiveDate)
          .balance,
      const Money(4126738),
    );
    expect(
      repository.eventById('card-20261005')!.status,
      CashFlowStatus.estimated,
    );
  });

  test('adding an already-paid current card bill updates cash once', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );

    final event = service.addCreditCard(
      CreditCard(
        id: 'card',
        name: '招商银行信用卡',
        statementDay: 22,
        paymentDay: 10,
        defaultExpectedBill: const Money(1200000),
      ),
      from: DateTime.utc(2026, 8, 27),
      currentBillAmount: const Money(1234567),
      currentBillPaid: true,
    );

    expect(event.effectiveDate, DateTime.utc(2026, 9, 10));
    expect(event.status, CashFlowStatus.settled);
    expect(event.expectedAmount, const Money(-1200000));
    expect(event.confirmedAmount, const Money(-1234567));
    expect(event.actualAmount, const Money(-1234567));
    expect(service.currentCash, const Money(3765433));
    expect(
      repository.cashPostingForEvent(event.id)!.amount,
      const Money(-1234567),
    );
    expect(repository.reminders, isEmpty);
  });

  test(
    'analysis repairs a missing current card payment after statement day',
    () {
      repository
        ..saveAccount(id: 'cash', name: 'Cash', balance: const Money(5000000))
        ..saveCreditCard(
          CreditCard(
            id: 'card',
            name: '招商银行信用卡',
            statementDay: 22,
            paymentDay: 10,
            defaultExpectedBill: const Money(1200000),
          ),
        );

      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 27),
        through: DateTime.utc(2026, 10, 15),
      );

      final september = repository.eventById('card-20260910')!;
      expect(september.status, CashFlowStatus.estimated);
      expect(september.expectedAmount, const Money(-1200000));
      final eventPoint = analysis.forecast.points.firstWhere(
        (point) => point.date == DateTime.utc(2026, 9, 10),
      );
      expect(eventPoint.balance, const Money(3800000));
      expect(repository.eventById('card-20261010'), isNotNull);
    },
  );

  test(
    'analysis backfills missing monthly card estimates after settlement',
    () {
      repository
        ..saveAccount(id: 'cash', name: 'Cash', balance: const Money(3200000))
        ..saveCreditCard(
          CreditCard(
            id: 'card',
            name: '招商银行信用卡',
            statementDay: 22,
            paymentDay: 10,
            defaultExpectedBill: const Money(1200000),
          ),
        )
        ..saveEvent(
          CashFlowEvent(
            id: 'card-20260910',
            name: '招商银行信用卡 还款',
            effectiveDate: DateTime.utc(2026, 9, 10),
            expectedAmount: const Money(-1200000),
            confirmedAmount: const Money(-2000000),
            actualAmount: const Money(-1800000),
          ),
          action: 'settled',
        );

      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 27),
        through: DateTime.utc(2026, 11, 25),
      );

      final october = repository.eventById('card-20261010')!;
      final november = repository.eventById('card-20261110')!;
      expect(october.status, CashFlowStatus.estimated);
      expect(october.expectedAmount, const Money(-1200000));
      expect(november.status, CashFlowStatus.estimated);
      final octoberIndex = analysis.forecast.points.indexWhere(
        (point) => point.date == DateTime.utc(2026, 10, 10),
      );
      expect(
        analysis.forecast.points[octoberIndex - 1].balance -
            analysis.forecast.points[octoberIndex].balance,
        const Money(1200000),
      );

      service.analyze(
        from: DateTime.utc(2026, 8, 27),
        through: DateTime.utc(2026, 11, 25),
      );
      expect(repository.revisionsForEvent(october.id), hasLength(1));
      expect(
        repository.events.where((event) => event.id.startsWith('card-')),
        hasLength(3),
      );
    },
  );

  test(
    'correcting a settled card payment applies only the cash difference',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      final event = service.addCreditCard(
        CreditCard(
          id: 'card',
          name: 'Main card',
          statementDay: 18,
          paymentDay: 5,
          defaultExpectedBill: const Money(800000),
        ),
        from: DateTime.utc(2026, 8, 19),
      );
      service.confirmCreditCardBill(event.id, const Money(805000));
      service.settleCreditCardPayment(event.id, const Money(805000));
      expect(service.currentCash, const Money(4195000));

      final corrected = service.correctSettledCreditCardPayment(
        event.id,
        const Money(900000),
      );

      expect(corrected.actualAmount, const Money(-900000));
      expect(service.currentCash, const Money(4100000));
      expect(service.latestSettledCreditCardPayment('card')!.id, event.id);
      expect(
        repository.cashPostingForEvent(event.id)!.amount,
        const Money(-900000),
      );
      expect(
        repository.revisionsForEvent(event.id).last.action,
        'credit_card_corrected',
      );
    },
  );

  test('editing a credit card replaces its upcoming estimated statement', () {
    service.addCreditCard(
      CreditCard(
        id: 'card',
        name: 'Main card',
        statementDay: 18,
        paymentDay: 5,
        defaultExpectedBill: const Money(800000),
      ),
      from: DateTime.utc(2026, 8, 6),
    );

    final updated = service.updateCreditCard(
      CreditCard(
        id: 'card',
        name: 'Travel card',
        statementDay: 20,
        paymentDay: 10,
        defaultExpectedBill: const Money(900000),
      ),
      from: DateTime.utc(2026, 8, 10),
    );

    expect(repository.eventById('card-20260905'), isNull);
    expect(repository.revisionsForEvent('card-20260905'), hasLength(1));
    expect(updated.effectiveDate, DateTime.utc(2026, 9, 10));
    expect(updated.expectedAmount, const Money(-900000));
    expect(repository.creditCards.single.name, 'Travel card');
    expect(repository.reminders.single.dueDate, DateTime.utc(2026, 8, 20));
  });

  test(
    'deleting a card preserves issued bill and removes future estimates',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      service.addCreditCard(
        CreditCard(
          id: 'card',
          name: 'Main card',
          statementDay: 22,
          paymentDay: 10,
          defaultExpectedBill: const Money(1200000),
        ),
        from: DateTime.utc(2026, 8, 27),
        currentBillAmount: const Money(1234567),
        currentBillPaid: false,
      );
      service.analyze(
        from: DateTime.utc(2026, 8, 27),
        through: DateTime.utc(2026, 11, 25),
      );

      service.deleteCreditCard('card', from: DateTime.utc(2026, 8, 27));

      expect(repository.creditCards, isEmpty);
      expect(
        repository.eventById('card-20260910')!.status,
        CashFlowStatus.confirmed,
      );
      expect(repository.eventById('card-20261010'), isNull);
      expect(repository.eventById('card-20261110'), isNull);
      expect(repository.revisionsForEvent('card-20261010'), hasLength(1));
      expect(service.currentCash, const Money(5000000));
    },
  );

  test('long-term investment creates no fictional return or reminder', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    final events = service.createInvestment(
      Investment(
        id: 'index-fund',
        name: 'Index fund',
        principal: const Money(3000000),
        investmentDate: DateTime.utc(2026, 8, 17),
      ),
    );

    expect(events, hasLength(1));
    expect(repository.eventById('index-fund-return'), isNull);
    expect(repository.reminders, isEmpty);
    expect(service.currentCash, const Money(2000000));

    service.updateInvestmentReturn(
      investmentId: 'index-fund',
      expectedAmount: const Money(3200000),
      expectedDate: DateTime.utc(2027, 8, 17),
    );

    expect(repository.eventById('index-fund-return'), isNotNull);
    expect(repository.reminders.single.dueDate, DateTime.utc(2027, 8, 17));
  });

  test(
    'trading-day investment affects forecast without changing current cash',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      final initial = service.createInvestment(
        Investment(
          id: 'daily-index',
          name: '指数基金',
          principal: const Money(1000000),
          investmentDate: DateTime.utc(2026, 9, 24),
          frequency: InvestmentFrequency.daily,
          endDate: DateTime.utc(2026, 9, 29),
          tradingDaysOnly: true,
        ),
        through: DateTime.utc(2026, 9, 24),
      );

      expect(initial, hasLength(1));
      expect(initial.single.status, CashFlowStatus.estimated);
      expect(service.currentCash, const Money(5000000));

      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 19),
        through: DateTime.utc(2026, 11, 30),
      );

      expect(
        repository.events.where(
          (event) => event.id.startsWith('daily-index-contribution-'),
        ),
        hasLength(3),
      );
      expect(analysis.forecast.points.last.balance, const Money(2000000));
      expect(service.currentCash, const Money(5000000));

      service.analyze(
        from: DateTime.utc(2026, 8, 19),
        through: DateTime.utc(2026, 11, 30),
      );
      expect(repository.events, hasLength(3));
      expect(
        repository.events.every(
          (event) => repository.revisionsForEvent(event.id).length == 1,
        ),
        isTrue,
      );
    },
  );

  test('editing an investment plan rebuilds only future estimated events', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    service.createInvestment(
      Investment(
        id: 'plan',
        name: '原定投',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 8, 31),
        frequency: InvestmentFrequency.monthly,
      ),
      through: DateTime.utc(2026, 10, 31),
    );
    service.settleEvent('plan-contribution-20260831', const Money(-100000));
    repository.saveEvent(
      repository
          .eventById('plan-contribution-20261031')!
          .confirm(const Money(-100000)),
      action: 'investment_plan_auto_confirmed',
    );

    final generated = service.updateInvestmentPlan(
      Investment(
        id: 'plan',
        name: '新定投',
        principal: const Money(200000),
        investmentDate: DateTime.utc(2026, 9, 7),
        frequency: InvestmentFrequency.weekly,
      ),
      from: DateTime.utc(2026, 9, 1),
      through: DateTime.utc(2026, 9, 30),
    );

    expect(repository.investmentById('plan')!.name, '新定投');
    expect(
      repository.investmentById('plan')!.frequency,
      InvestmentFrequency.weekly,
    );
    expect(generated, hasLength(4));
    expect(
      generated.every((event) => event.expectedAmount == const Money(-200000)),
      isTrue,
    );
    expect(repository.eventById('plan-contribution-20260930'), isNull);
    expect(
      repository.revisionsForEvent('plan-contribution-20260930'),
      hasLength(1),
    );
    expect(
      repository.eventById('plan-contribution-20260831')!.status,
      CashFlowStatus.settled,
    );
    expect(
      repository.eventById('plan-contribution-20261031')!.status,
      CashFlowStatus.confirmed,
    );
    expect(service.currentCash, const Money(4900000));
  });

  test('stopping an investment plan preserves non-estimated history', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    service.createInvestment(
      Investment(
        id: 'plan',
        name: '指数定投',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 8, 19),
        frequency: InvestmentFrequency.monthly,
        reserveDays: 30,
      ),
      through: DateTime.utc(2026, 10, 19),
    );
    service.settleEvent('plan-contribution-20260819', const Money(-100000));
    repository.saveEvent(
      repository
          .eventById('plan-contribution-20261019')!
          .confirm(const Money(-100000)),
      action: 'investment_plan_auto_confirmed',
    );

    service.stopInvestmentPlan('plan', from: DateTime.utc(2026, 9, 1));

    expect(repository.investmentById('plan')!.isActive, isFalse);
    expect(repository.investmentById('plan')!.reserveDays, 30);
    expect(repository.eventById('plan-contribution-20260919'), isNull);
    expect(
      repository.revisionsForEvent('plan-contribution-20260919'),
      hasLength(1),
    );
    expect(
      repository.eventById('plan-contribution-20260819')!.status,
      CashFlowStatus.settled,
    );
    expect(
      repository.eventById('plan-contribution-20261019')!.status,
      CashFlowStatus.confirmed,
    );
    expect(service.currentCash, const Money(4900000));

    service.analyze(
      from: DateTime.utc(2026, 9, 1),
      through: DateTime.utc(2026, 12, 31),
    );
    expect(repository.eventById('plan-contribution-20260919'), isNull);
    expect(repository.eventById('plan-contribution-20261119'), isNull);
    expect(repository.eventById('plan-contribution-20261219'), isNull);
  });

  test('daily investment liquidity is grouped by its reserve period', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    service.createInvestment(
      Investment(
        id: 'daily-plan',
        name: '每日定投',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 9, 1),
        frequency: InvestmentFrequency.daily,
        endDate: DateTime.utc(2026, 9, 30),
        reserveDays: 14,
      ),
      through: DateTime.utc(2026, 9, 30),
    );

    final analysis = service.analyze(
      from: DateTime.utc(2026, 9, 1),
      through: DateTime.utc(2026, 9, 30),
      deployment: const Money(5000000),
    );

    expect(analysis.forecast.minimumBalance, const Money(2000000));
    expect(analysis.deployableCapital, const Money(2000000));
    expect(analysis.investmentReserve, const Money(1400000));
    expect(analysis.temporaryDeployableCapital, const Money(3600000));
    expect(analysis.requiredReturnSchedule.map((item) => item.date), [
      DateTime.utc(2026, 9, 15),
      DateTime.utc(2026, 9, 29),
    ]);
    expect(
      analysis.requiredReturnSchedule.map((item) => item.incrementalReturn),
      [const Money(1400000), const Money(200000)],
    );
  });

  test('investment confirmation settles immediately and posts actual cash', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    service.createInvestment(
      Investment(
        id: 'manual-plan',
        name: '手动定投',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 9, 1),
        frequency: InvestmentFrequency.monthly,
      ),
      through: DateTime.utc(2026, 9, 1),
    );

    final completed = service.confirmEvent(
      'manual-plan-contribution-20260901',
      const Money(-80000),
    );

    expect(completed.status, CashFlowStatus.settled);
    expect(completed.confirmedAmount, isNull);
    expect(completed.actualAmount, const Money(-80000));
    expect(service.currentCash, const Money(4920000));
    expect(
      repository
          .cashPostingForEvent('manual-plan-contribution-20260901')!
          .amount,
      const Money(-80000),
    );
    expect(repository.reminders, isEmpty);

    final reverted = service.revertEventStatus(
      'manual-plan-contribution-20260901',
    );
    expect(reverted.status, CashFlowStatus.estimated);
    expect(service.currentCash, const Money(5000000));
    expect(
      repository.cashPostingForEvent('manual-plan-contribution-20260901'),
      isNull,
    );
  });

  test(
    'legacy confirmed investment is not posted until explicitly completed',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      service.createInvestment(
        Investment(
          id: 'legacy-plan',
          name: '旧版定投',
          principal: const Money(100000),
          investmentDate: DateTime.utc(2026, 9, 1),
          frequency: InvestmentFrequency.monthly,
        ),
        through: DateTime.utc(2026, 9, 1),
      );
      repository.saveEvent(
        repository
            .eventById('legacy-plan-contribution-20260901')!
            .confirm(const Money(-90000)),
        action: 'investment_plan_auto_confirmed',
      );

      expect(service.currentCash, const Money(5000000));
      final completed = service.completeInvestmentContribution(
        'legacy-plan-contribution-20260901',
        const Money(90000),
      );

      expect(completed.status, CashFlowStatus.settled);
      expect(completed.confirmedAmount, const Money(-90000));
      expect(completed.actualAmount, const Money(-90000));
      expect(service.currentCash, const Money(4910000));
    },
  );

  test('investment plan auto-completes only due contributions', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );

    final events = service.createInvestment(
      Investment(
        id: 'auto-plan',
        name: '自动定投',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 9, 1),
        frequency: InvestmentFrequency.daily,
        autoConfirm: true,
      ),
      through: DateTime.utc(2026, 9, 3),
      asOf: DateTime.utc(2026, 9, 2),
    );

    expect(events.map((event) => event.status), [
      CashFlowStatus.settled,
      CashFlowStatus.settled,
      CashFlowStatus.estimated,
    ]);
    expect(events.first.confirmedAmount, isNull);
    expect(events.first.actualAmount, const Money(-100000));
    expect(service.currentCash, const Money(4800000));
    expect(
      repository.cashPostingForEvent(events.first.id)!.amount,
      const Money(-100000),
    );
  });

  test(
    'backdated plan amount correction updates settled cash by difference',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      service.createInvestment(
        Investment(
          id: 'limited-plan',
          name: '限额定投',
          principal: const Money(100000),
          investmentDate: DateTime.utc(2026, 8, 30),
          frequency: InvestmentFrequency.daily,
        ),
        through: DateTime.utc(2026, 9, 5),
      );
      for (final date in ['20260830', '20260831', '20260901']) {
        service.settleEvent(
          'limited-plan-contribution-$date',
          const Money(-100000),
        );
      }
      repository.saveEvent(
        repository
            .eventById('limited-plan-contribution-20260902')!
            .confirm(const Money(-100000)),
        action: 'investment_plan_auto_confirmed',
      );
      repository.saveEvent(
        repository
            .eventById('limited-plan-contribution-20260905')!
            .confirm(const Money(-90000)),
        action: 'investment_plan_auto_confirmed',
      );

      service.updateInvestmentPlan(
        Investment(
          id: 'limited-plan',
          name: '限额定投',
          principal: const Money(50000),
          investmentDate: DateTime.utc(2026, 8, 30),
          frequency: InvestmentFrequency.daily,
        ),
        from: DateTime.utc(2026, 8, 31),
        through: DateTime.utc(2026, 9, 10),
        asOf: DateTime.utc(2026, 9, 3),
      );

      expect(service.currentCash, const Money(4800000));
      expect(
        repository
            .eventById('limited-plan-contribution-20260830')!
            .actualAmount,
        const Money(-100000),
      );
      expect(
        repository
            .eventById('limited-plan-contribution-20260831')!
            .actualAmount,
        const Money(-50000),
      );
      expect(
        repository
            .cashPostingForEvent('limited-plan-contribution-20260901')!
            .amount,
        const Money(-50000),
      );
      expect(
        repository
            .eventById('limited-plan-contribution-20260902')!
            .confirmedAmount,
        const Money(-50000),
      );
      expect(
        repository
            .eventById('limited-plan-contribution-20260903')!
            .expectedAmount,
        const Money(-50000),
      );
      expect(
        repository
            .eventById('limited-plan-contribution-20260905')!
            .confirmedAmount,
        const Money(-90000),
      );
      expect(
        repository.investmentById('limited-plan')!.generationStartDate,
        DateTime.utc(2026, 8, 31),
      );
      expect(
        repository.revisionsForEvent('limited-plan-contribution-20260831'),
        hasLength(3),
      );
    },
  );

  test('status correction appends history and restores reminder', () {
    service.createEvent(
      CashFlowEvent(
        id: 'salary',
        name: 'Salary',
        effectiveDate: DateTime.utc(2026, 9, 15),
        expectedAmount: const Money(2500000),
      ),
    );
    service.confirmEvent('salary', const Money(2480000));
    service.settleEvent('salary', const Money(2453200));
    expect(repository.reminders, isEmpty);
    expect(service.currentCash, const Money(2453200));

    final corrected = service.revertEventStatus('salary');

    expect(corrected.status, CashFlowStatus.confirmed);
    expect(service.currentCash, Money.zero);
    expect(repository.cashPostingForEvent('salary'), isNull);
    expect(repository.reminders.single.relatedId, 'salary');
    expect(repository.revisionsForEvent('salary').map((item) => item.action), [
      'manual_created',
      'confirmed',
      'settled',
      'status_reverted',
    ]);
  });

  test('settled event can be edited while preserving lifecycle history', () {
    service.createEvent(
      CashFlowEvent(
        id: 'salary',
        name: 'Salary',
        effectiveDate: DateTime.utc(2026, 8, 15),
        expectedAmount: const Money(2500000),
      ),
    );
    service.confirmEvent('salary', const Money(2480000));
    service.settleEvent('salary', const Money(2453200));
    expect(service.currentCash, const Money(2453200));

    final edited = service.editEvent(
      'salary',
      name: 'August salary',
      effectiveDate: DateTime.utc(2026, 8, 16),
      amount: const Money(2460000),
    );

    expect(edited.status, CashFlowStatus.settled);
    expect(edited.expectedAmount, const Money(2500000));
    expect(edited.confirmedAmount, const Money(2480000));
    expect(edited.actualAmount, const Money(2460000));
    expect(service.currentCash, const Money(2460000));
    expect(repository.reminders, isEmpty);
    expect(repository.revisionsForEvent('salary').map((item) => item.action), [
      'manual_created',
      'confirmed',
      'settled',
      'event_edited',
    ]);
  });

  test('legacy settled event can be posted to current cash exactly once', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    repository.saveEvent(
      CashFlowEvent(
        id: 'legacy-card',
        name: 'Legacy card payment',
        effectiveDate: DateTime.utc(2026, 8, 18),
        expectedAmount: const Money(-800000),
        confirmedAmount: const Money(-810000),
        actualAmount: const Money(-805000),
      ),
      action: 'credit_card_settled',
    );

    expect(service.isEventPosted('legacy-card'), isFalse);
    service.postSettledEvent('legacy-card');
    expect(service.currentCash, const Money(4195000));
    expect(service.isEventPosted('legacy-card'), isTrue);

    service.editEvent(
      'legacy-card',
      name: 'Corrected card payment',
      effectiveDate: DateTime.utc(2026, 8, 18),
      amount: const Money(-900000),
    );
    expect(service.currentCash, const Money(4100000));
    expect(
      repository.cashPostingForEvent('legacy-card')!.amount,
      const Money(-900000),
    );

    service.postSettledEvent('legacy-card');
    expect(service.currentCash, const Money(4100000));
  });

  test(
    'investment return is not automatic and partial receipt schedules rest',
    () {
      final investment = Investment(
        id: 'deposit',
        name: 'Deposit',
        principal: const Money(3000000),
        investmentDate: DateTime.utc(2026, 8, 17),
        expectedReturn: const Money(3060000),
        expectedReturnDate: DateTime.utc(2026, 10, 15),
      );
      service.createInvestment(investment);

      expect(
        repository.eventById('deposit-return')!.status,
        CashFlowStatus.estimated,
      );
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 10, 15));

      final events = service.recordInvestmentReturn(
        investmentId: 'deposit',
        received: const Money(2000000),
        remainingDate: DateTime.utc(2026, 10, 30),
      );
      expect(events.first.actualAmount, const Money(2000000));
      expect(events.last.expectedAmount, const Money(1060000));
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 10, 30));
      expect(repository.reminders.single.relatedId, events.last.id);
      expect(service.currentCash, const Money(-1000000));
    },
  );

  test(
    'delayed investment return updates source, event, reminder, and history',
    () {
      service.createInvestment(
        Investment(
          id: 'deposit',
          name: 'Deposit',
          principal: const Money(3000000),
          investmentDate: DateTime.utc(2026, 8, 17),
          expectedReturn: const Money(3060000),
          expectedReturnDate: DateTime.utc(2026, 10, 15),
        ),
      );

      service.updateInvestmentReturn(
        investmentId: 'deposit',
        expectedAmount: const Money(3070000),
        expectedDate: DateTime.utc(2026, 10, 30),
      );

      expect(
        repository.investmentById('deposit')!.expectedReturn,
        const Money(3070000),
      );
      expect(
        repository.eventById('deposit-return')!.effectiveDate,
        DateTime.utc(2026, 10, 30),
      );
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 10, 30));
      expect(repository.revisionsForEvent('deposit-return'), hasLength(2));
    },
  );

  test(
    'balance adjustment updates current cash without double-counting it',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      final adjustment = service.recordBalanceAdjustment(
        adjustmentId: 'adjustment-1',
        accountId: 'cash',
        actualBalance: const Money(4800000),
        at: DateTime.utc(2026, 8, 19),
      );

      expect(adjustment!.actualAmount, const Money(-200000));
      expect(adjustment.name, '现金余额调整');
      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 19),
        through: DateTime.utc(2026, 8, 20),
      );
      expect(analysis.currentCash, const Money(4800000));
      expect(analysis.forecast.points.first.balance, const Money(4800000));
    },
  );

  test(
    'analysis combines repository data into forecast and liquidity output',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      repository.saveEvent(
        CashFlowEvent(
          id: 'outflow-1',
          name: 'Outflow 1',
          effectiveDate: DateTime.utc(2026, 9, 25),
          expectedAmount: const Money(-800000),
        ),
      );
      repository.saveEvent(
        CashFlowEvent(
          id: 'outflow-2',
          name: 'Outflow 2',
          effectiveDate: DateTime.utc(2026, 10, 5),
          expectedAmount: const Money(-700000),
        ),
      );

      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 19),
        through: DateTime.utc(2026, 10, 31),
        deployment: const Money(5000000),
      );
      expect(analysis.forecast.minimumBalance, const Money(3500000));
      expect(analysis.deployableCapital, const Money(3500000));
      expect(
        analysis.requiredReturnSchedule.map((item) => item.cumulativeReturn),
        [const Money(800000), const Money(1500000)],
      );
    },
  );

  test('remaining analysis starts from a selected forecast balance', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    service
      ..createEvent(
        CashFlowEvent(
          id: 'rent',
          name: 'Rent',
          effectiveDate: DateTime.utc(2026, 9, 1),
          expectedAmount: const Money(-800000),
        ),
      )
      ..createEvent(
        CashFlowEvent(
          id: 'salary',
          name: 'Salary',
          effectiveDate: DateTime.utc(2026, 9, 15),
          expectedAmount: const Money(2500000),
        ),
      );

    final analysis = service.analyzeRemainingFromBalance(
      balance: const Money(6700000),
      from: DateTime.utc(2026, 9, 20),
      through: DateTime.utc(2026, 11, 17),
    );

    expect(analysis.currentCash, const Money(6700000));
    expect(analysis.deployableCapital, const Money(6700000));
    expect(analysis.forecast.minimumBalance, const Money(6700000));
    expect(analysis.requiredReturnSchedule, isEmpty);
  });

  test('selected-date deployment creates a later return requirement', () {
    service
      ..createEvent(
        CashFlowEvent(
          id: 'housing-fund',
          name: 'Housing fund',
          effectiveDate: DateTime.utc(2026, 9, 25),
          expectedAmount: const Money(400000),
        ),
      )
      ..createEvent(
        CashFlowEvent(
          id: 'card-payment',
          name: 'Card payment',
          effectiveDate: DateTime.utc(2026, 10, 10),
          expectedAmount: const Money(-1200000),
        ),
      );

    final analysis = service.analyzeRemainingFromBalance(
      balance: const Money(7500000),
      from: DateTime.utc(2026, 9, 18),
      through: DateTime.utc(2026, 11, 17),
    );

    expect(analysis.requiredReturnSchedule, hasLength(1));
    expect(
      analysis.requiredReturnSchedule.single.date,
      DateTime.utc(2026, 10, 10),
    );
    expect(
      analysis.requiredReturnSchedule.single.incrementalReturn,
      const Money(800000),
    );
    expect(analysis.deployableCapital, const Money(6700000));
  });

  test('clearing all data is atomic and preserves the database schema', () {
    repository
      ..saveAccount(id: 'cash', name: 'Cash', balance: const Money(5000000))
      ..saveRule(
        CashFlowRule(
          id: 'salary-rule',
          name: 'Salary',
          amount: const Money(2500000),
          startDate: DateTime.utc(2026, 9, 15),
          frequency: RecurrenceFrequency.monthly,
        ),
      )
      ..saveIncome(
        IncomeSource(
          id: 'salary',
          name: 'Salary',
          expectedAmount: const Money(2500000),
          startDate: DateTime.utc(2026, 9, 15),
          frequency: RecurrenceFrequency.monthly,
        ),
      )
      ..saveCreditCard(
        CreditCard(
          id: 'card',
          name: 'Main card',
          statementDay: 18,
          paymentDay: 5,
          defaultExpectedBill: const Money(800000),
        ),
      )
      ..saveInvestment(
        Investment(
          id: 'deposit',
          name: 'Deposit',
          principal: const Money(3000000),
          investmentDate: DateTime.utc(2026, 8, 17),
        ),
      )
      ..saveTaxProfile(
        id: 'cn-2026',
        jurisdiction: 'CN',
        taxYear: 2026,
        ruleVersion: '2026.1',
      )
      ..saveEvent(
        CashFlowEvent(
          id: 'settled-event',
          name: 'Settled event',
          effectiveDate: DateTime.utc(2026, 8, 19),
          expectedAmount: const Money(-800000),
          actualAmount: const Money(-805000),
        ),
        action: 'settled',
      )
      ..saveCashPosting(
        eventId: 'settled-event',
        accountId: 'cash',
        amount: const Money(-805000),
      )
      ..saveReminder(
        Reminder(
          id: 'event-reminder',
          title: 'Reminder',
          dueDate: DateTime.utc(2026, 8, 19),
          relatedId: 'settled-event',
        ),
      );

    service.clearAllData();

    expect(service.currentCash, Money.zero);
    expect(service.events, isEmpty);
    expect(service.incomeSources, isEmpty);
    expect(service.creditCards, isEmpty);
    expect(service.investments, isEmpty);
    expect(service.reminders, isEmpty);
    expect(service.revisionsForEvent('settled-event'), isEmpty);
    expect(database.userVersion, AppDatabase.schemaVersion);
    for (final table in [
      'accounts',
      'cash_flow_rules',
      'cash_flow_events',
      'cash_flow_event_revisions',
      'cash_postings',
      'credit_cards',
      'income_sources',
      'investments',
      'tax_profiles',
      'reminders',
    ]) {
      final count = database.connection
          .select('SELECT COUNT(*) AS count FROM $table')
          .single['count'];
      expect(count, 0, reason: '$table should be empty');
    }
  });
}
